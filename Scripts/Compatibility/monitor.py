"""Read-only upstream monitor. Upstream content is data, never executable code.

This module has no process-lifecycle, local-app, credential-store or installation API.
A source reference is NOT permission for MPH to stop a daemon.
"""
import concurrent.futures
import datetime
import hashlib
import json
import os
import pathlib
import re
import time
import urllib.error
import urllib.parse
import urllib.request

UPSTREAM = 'multica-ai/multica'
API = 'https://api.github.com/repos/' + UPSTREAM
RAW = 'https://raw.githubusercontent.com/' + UPSTREAM
SHA = re.compile(r'[0-9a-f]{40}')
TAG = re.compile(r'v[0-9]+\.[0-9]+\.[0-9]+(?:[-.][A-Za-z0-9.-]+)?')
LIMIT = 16 * 1024 * 1024
FILES = (
    'apps/desktop/package.json', 'package.json',
    'apps/desktop/src/main/updater.ts',
    'apps/desktop/src/main/daemon-manager.ts',
    'apps/desktop/src/main/daemon-spawn-env.ts',
    'apps/desktop/src/main/daemon-profile.ts',
    'apps/desktop/src/main/version-decision.ts',
    'apps/desktop/src/main/update-install-gate.ts',
    'apps/desktop/src/main/main-app.ts',
    'server/internal/cli/config.go', 'server/internal/daemon/config.go',
    'server/internal/daemon/health.go', 'server/internal/daemon/daemon.go',
    'server/internal/daemon/auto_update.go',
    'server/cmd/multica/cmd_config.go', 'server/cmd/multica/cmd_daemon.go',
    'server/cmd/multica/cmd_daemon_autostart.go',
    'server/cmd/multica/cmd_daemon_autostart_darwin.go',
)
PREFIXES = ('apps/desktop/src/main/', 'apps/desktop/src/preload/',
            'server/internal/daemon/', 'server/internal/cli/',
            'server/internal/agent/', 'server/internal/runtime/',
            'server/cmd/multica/', '.github/workflows/')
DEPENDENCIES = ('pnpm-lock.yaml', 'pnpm-workspace.yaml', 'package.json',
                'apps/desktop/package.json', 'server/go.mod', 'server/go.sum')
HEALTH_KEYS = ('active_task_count', 'running_task_count',
               'resource_wait_task_count', 'pending_terminal_report_count',
               'has_active_environments', 'pid', 'profile', 'cli_version', 'cli_commit')


class CheckError(Exception):
    """Only fixed diagnostic codes are exposed, never headers or server payloads."""


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


def valid_tag(tag):
    if not isinstance(tag, str) or len(tag) > 80 or not TAG.fullmatch(tag):
        raise CheckError('invalid_tag')
    return tag


def valid_sha(sha):
    if not isinstance(sha, str) or not SHA.fullmatch(sha):
        raise CheckError('invalid_commit_or_object')
    return sha


def valid_path(path):
    if (not isinstance(path, str) or len(path) > 512 or not path or
            path.startswith('/') or '\\' in path or
            any(part in ('', '.', '..') for part in path.split('/')) or
            any(ord(char) < 32 or ord(char) == 127 for char in path)):
        raise CheckError('invalid_source_path')
    return path


def monitored(path):
    return path in FILES or path in DEPENDENCIES or path.startswith(PREFIXES)


class Client:
    def __init__(self, token=None):
        self.token = token
        self.opener = urllib.request.build_opener(NoRedirect())

    def read(self, url, limit=LIMIT):
        host = urllib.parse.urlsplit(url)
        if host.scheme != 'https' or host.netloc not in ('api.github.com', 'raw.githubusercontent.com'):
            raise CheckError('untrusted_download_host')
        headers = {'User-Agent': 'MPH-read-only-compatibility-monitor',
                   'Accept': 'application/vnd.github+json' if host.netloc == 'api.github.com' else 'text/plain'}
        if self.token and host.netloc == 'api.github.com':
            headers['Authorization'] = 'Bearer ' + self.token
        request = urllib.request.Request(url, headers=headers)
        for attempt in range(2):
            try:
                with self.opener.open(request, timeout=20) as response:
                    if response.status != 200:
                        raise CheckError('unexpected_http_status')
                    body = response.read(limit + 1)
                    if len(body) > limit:
                        raise CheckError('response_too_large')
                    return body
            except urllib.error.HTTPError as error:
                if attempt == 0 and error.code in (408, 429, 500, 502, 503, 504):
                    time.sleep(1)
                    continue
                if error.code in (403, 429):
                    raise CheckError('github_access_or_rate_limit') from None
                if error.code == 404:
                    raise CheckError('upstream_object_not_found') from None
                raise CheckError('upstream_http_error') from None
            except (OSError, ValueError):
                if attempt == 0:
                    time.sleep(1)
                    continue
                raise CheckError('network_or_tls_unavailable') from None

    def json(self, suffix):
        try:
            value = json.loads(self.read(API + suffix))
        except (ValueError, UnicodeError):
            raise CheckError('invalid_upstream_json') from None
        if not isinstance(value, dict):
            raise CheckError('invalid_upstream_object')
        return value

    def release(self, tag=None):
        if tag:
            return {'tag_name': valid_tag(tag), 'selection': 'explicit-tag'}
        value = self.json('/releases/latest')
        valid_tag(value.get('tag_name'))
        if value.get('draft') is not False or value.get('prerelease') is not False:
            raise CheckError('latest_release_not_stable')
        return {'tag_name': value['tag_name'], 'selection': 'latest-stable'}

    def resolve(self, tag):
        value = self.json('/git/ref/tags/' + urllib.parse.quote(valid_tag(tag), safe=''))
        if value.get('ref') != 'refs/tags/' + tag:
            raise CheckError('tag_identity_mismatch')
        obj = value.get('object', {})
        seen = set()
        for _ in range(5):
            sha = valid_sha(obj.get('sha'))
            if sha in seen:
                raise CheckError('tag_cycle')
            seen.add(sha)
            if obj.get('type') == 'commit':
                return sha
            if obj.get('type') != 'tag':
                raise CheckError('unsupported_tag_object')
            value = self.json('/git/tags/' + sha)
            if value.get('sha') != sha:
                raise CheckError('tag_object_mismatch')
            obj = value.get('object', {})
        raise CheckError('tag_depth_exceeded')

    def tree(self, commit):
        commit = valid_sha(commit)
        value = self.json('/git/commits/' + commit)
        if value.get('sha') != commit:
            raise CheckError('commit_identity_mismatch')
        tree_sha = valid_sha(value.get('tree', {}).get('sha'))
        value = self.json('/git/trees/' + tree_sha + '?recursive=1')
        if value.get('sha') != tree_sha or value.get('truncated') is not False:
            raise CheckError('incomplete_source_tree')
        return select_tree(value.get('tree'))

    def source(self, commit, path):
        return self.read(RAW + '/' + valid_sha(commit) + '/' +
                         urllib.parse.quote(valid_path(path), safe='/'), 2 * 1024 * 1024)


def select_tree(entries):
    if not isinstance(entries, list) or len(entries) > 100000:
        raise CheckError('invalid_source_tree')
    result = {}
    seen = set()
    for entry in entries:
        if not isinstance(entry, dict):
            raise CheckError('invalid_tree_entry')
        path = valid_path(entry.get('path'))
        if path in seen:
            raise CheckError('duplicate_tree_path')
        seen.add(path)
        sha = valid_sha(entry.get('sha'))
        if entry.get('type') not in ('blob', 'tree', 'commit'):
            raise CheckError('invalid_tree_type')
        if entry['type'] != 'tree' and monitored(path):
            result[path] = {'sha': sha, 'mode': entry.get('mode'), 'type': entry['type']}
    if not result:
        raise CheckError('empty_monitored_tree')
    return result


def snapshot(client, commit):
    tree = client.tree(commit)
    files = {}
    def fetch(path):
        entry = tree.get(path)
        if not entry:
            return path, {'sha256': None, 'present': False}, ''
        if entry['type'] != 'blob' or entry['mode'] not in ('100644', '100755'):
            raise CheckError('contract_source_not_regular_file')
        body = client.source(commit, path)
        identity = hashlib.sha1(b'blob ' + str(len(body)).encode('ascii') + b'\0' + body).hexdigest()
        if identity != entry['sha']:
            raise CheckError('source_blob_identity_mismatch')
        try:
            text = body.decode('utf-8')
        except UnicodeError:
            raise CheckError('non_text_contract_source') from None
        return path, {'sha256': hashlib.sha256(body).hexdigest(), 'present': True}, text
    texts = {}
    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
        for path, entry, text in pool.map(fetch, FILES):
            files[path] = entry
            texts[path] = text
    return {'tree': tree, 'files': files}, texts


def load_reference(path):
    try:
        if path.is_symlink() or path.stat().st_size > 2 * LIMIT:
            raise CheckError('invalid_reference_file')
        value = json.loads(path.read_text(encoding='utf-8'))
        if (type(value.get('schema')) is not int or value['schema'] != 1 or
                value.get('upstream') != UPSTREAM or
                value.get('review_status') != 'reviewed-source-reference' or
                value.get('watch_files') != list(FILES) or
                value.get('watch_prefixes') != list(PREFIXES) or
                value.get('watch_dependencies') != list(DEPENDENCIES)):
            raise CheckError('reference_not_reviewed_or_schema_changed')
        valid_tag(value['tag']);valid_sha(value['commit'])
        files = value['snapshot']['files']; tree = value['snapshot']['tree']
        if not isinstance(files, dict) or set(files) != set(FILES) or not isinstance(tree, dict) or not tree:
            raise CheckError('invalid_reference_snapshot')
        for path, entry in tree.items():
            valid_path(path);valid_sha(entry['sha'])
            if not monitored(path) or entry['type'] not in ('blob', 'commit') or entry['mode'] not in ('100644','100755','120000','160000'):
                raise CheckError('invalid_reference_tree_entry')
        for path, entry in files.items():
            if entry.get('present') is not True or not re.fullmatch(r'[0-9a-f]{64}', entry.get('sha256', '')) or path not in tree:
                raise CheckError('incomplete_reference_contract')
        return value
    except (OSError, ValueError, KeyError, TypeError, AttributeError):
        raise CheckError('invalid_reference_file') from None


def reference_proposal(tag, commit, data):
    return {'schema': 1, 'upstream': UPSTREAM, 'tag': tag, 'commit': commit,
            'review_status': 'UNREVIEWED-do-not-use-as-baseline',
            'watch_files': list(FILES), 'watch_prefixes': list(PREFIXES),
            'watch_dependencies': list(DEPENDENCIES), 'snapshot': data}


def changes(before, after):
    return [{'path': path, 'change': 'added' if path not in before else 'removed' if path not in after else 'modified'}
            for path in sorted(set(before) | set(after)) if before.get(path) != after.get(path)]


def signals(texts):
    health = texts.get('server/internal/daemon/health.go', '')
    cli = texts.get('server/cmd/multica/cmd_config.go', '')
    return {'health_field_declarations_present': all(re.search(r'json:"' + key + r'(?:,omitempty)?"', health) for key in HEALTH_KEYS),
            'shutdown_route_literal_present': '"/shutdown"' in health,
            'proxy_named_cli_key_seen': bool(re.search(r'"[a-z_]*proxy[a-z_]*"', cli)),
            'interpretation': 'Text signals are review hints, not semantic or safety proofs.'}


def check(client, reference, tag=None):
    report = {'schema': 1, 'upstream': UPSTREAM,
              'checked_at_utc': datetime.datetime.now(datetime.timezone.utc).isoformat(),
              'status': 'inconclusive', 'production_auto_stop_approved': False,
              'reference': {'tag': reference['tag'], 'commit': reference['commit']},
              'candidate': None, 'error_code': None}
    try:
        release = client.release(tag)
        commit = client.resolve(release['tag_name'])
        report['candidate'] = {'tag': release['tag_name'], 'commit': commit,
                               'selection': release['selection'],
                               'source_url': 'https://github.com/' + UPSTREAM + '/tree/' + commit}
        current, texts = snapshot(client, commit)
        delta = changes(reference['snapshot']['tree'], current['tree'])
        contract_delta = changes(reference['snapshot']['files'], current['files'])
        missing = [path for path in FILES if not current['files'][path]['present']]
        same_identity = (commit == reference['commit'] and release['tag_name'] == reference['tag'])
        report.update(status='reference-match' if same_identity and not delta and not contract_delta else 'review-required',
                      monitored_changes=delta, contract_changes=contract_delta,
                      missing_contract_files=missing, signals=signals(texts),
                      compare_url='https://github.com/' + UPSTREAM + '/compare/' + reference['commit'] + '...' + commit)
        if same_identity and (delta or contract_delta):
            report.update(status='inconclusive', error_code='pinned_reference_content_mismatch')
        if report['signals']['health_field_declarations_present'] is False or report['signals']['shutdown_route_literal_present'] is False:
            if report['status'] == 'reference-match':
                report.update(status='inconclusive', error_code='reference_contract_signal_missing')
        return report, reference_proposal(release['tag_name'], commit, current)
    except CheckError as error:
        report['error_code'] = str(error)
        return report, None
    except (AttributeError, KeyError, TypeError, ValueError):
        report['error_code'] = 'unexpected_upstream_schema'
        return report, None


def markdown(report):
    lines = ['# Multica 更新兼容性检测', '', '**结果：' + report['status'] + '**', '',
             '本报告不批准自动停止、不安装更新、不修改 MPH 兼容清单。', '',
             '- 参考版本：`' + report['reference']['tag'] + '`',
             '- 检测时间（UTC）：' + report['checked_at_utc']]
    candidate = report.get('candidate')
    if candidate:
        lines.extend(['- 官方候选：`' + candidate['tag'] + '` / `' + candidate['commit'] + '`',
                      '- [固定源码](' + candidate['source_url'] + ')'])
    if report.get('error_code'):
        lines.extend(['', '无法确认：`' + report['error_code'] + '`。保留所有现有进程和停止权限。'])
    if 'monitored_changes' in report:
        lines.extend(['', '- 监测范围文件变化：' + str(len(report['monitored_changes'])),
                      '- 关键接口文件变化：' + str(len(report['contract_changes'])),
                      '- [完整提交比较](' + report['compare_url'] + ')', '',
                      '| 文件 | 变化 |', '|---|---|'])
        for item in report['monitored_changes']:
            # A path is untrusted data; escape Markdown metacharacters.
            path = item['path'].replace('&', '&amp;').replace('<', '&lt;').replace('>', '&gt;').replace('|', '&#124;').replace('`', '&#96;')
            lines.append('| ' + path + ' | ' + item['change'] + ' |')
    lines.extend(['', 'reference-match 仅表示与已审查源码参考完全一致；review-required 需审查变化并完成适用验收；inconclusive 表示无法确认。',
                  '', '字段文字相似、哈希一致和隔离测试通过均不能替代真实升级、任务与签名验收。',
                  '官方检查与停止仍非原子接口。真实 ShipIt 更新、登录项、新旧 Agent 模型任务、Intel 和系统矩阵须在专用 Mac / VM 验证。', ''])
    return '\n'.join(lines)


def write_report(output, report, proposal=None):
    output.mkdir(parents=True, exist_ok=True)
    for name, value in [('compatibility.json', report), ('candidate-reference.json', proposal)]:
        path = output/name
        if value is not None:
            path.write_text(json.dumps(value, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
        elif path.exists():
            path.unlink()  # Never leave a stale successful proposal beside a failure.
    (output/'SUMMARY.md').write_text(markdown(report), encoding='utf-8')
