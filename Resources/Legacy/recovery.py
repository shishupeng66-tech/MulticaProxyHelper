"""Bounded, profile-scoped recovery. Never signal a daemon or modify its data.

Audited daemon identities and health source digests live in compatibility.json.
/health and /shutdown are separate requests (upstream has no atomic idle-stop).
Recheck immediately before POST and fail closed on every unknown observation.
"""
import ctypes, fcntl, hashlib, json, os, pathlib, plistlib, re, subprocess, time
import urllib.request

COUNTS = ('active_task_count', 'running_task_count', 'resource_wait_task_count',
          'pending_terminal_report_count')
RUNTIMES = {'codex', 'claude', 'claude-code', 'codebuddy', 'gemini', 'opencode', 'aider', 'goose', 'hermes', 'node', 'python', 'python3'}
# Historical fixture identity; production approval uses only compatibility.json.
COMMIT = '6fa2e2ea96c54985dc159f4447c918b486f2cd1d'


def refuse(reason, hint='请等待任务结束后再次打开 MPH；若状态仍不可确认，请联系信息科查看诊断。'):
    raise RuntimeError(reason + '；未强制停止任何进程。' + hint)


def approved_protocol(version, commit, resource=None, short_commit=False):
    path = resource or pathlib.Path(__file__).with_name('compatibility.json')
    try:
        if path.is_symlink() or path.stat().st_size > 65536:
            return False
        data = json.loads(path.read_text())
        if (not isinstance(data,dict) or type(data.get('schema')) is not int or
                data['schema'] != 1 or data.get('contract') != 'local-health-post-shutdown-v1'):
            return False
        if not isinstance(version,str) or not isinstance(commit,str):
            return False
        size = r'[0-9a-f]{10,40}' if short_commit else r'[0-9a-f]{40}'
        if not re.fullmatch(size,commit):
            return False
        entries = data['entries']
        if not isinstance(entries,list) or not 0 < len(entries) <= 64:
            return False
        for entry in entries:
            if (not isinstance(entry,dict) or not isinstance(entry.get('version'),str) or
                    not re.fullmatch(r'[A-Za-z0-9.+-]{1,40}',entry['version']) or
                    not isinstance(entry.get('commit'),str) or
                    not re.fullmatch(r'[0-9a-f]{40}',entry['commit']) or
                    not isinstance(entry.get('health_source_sha256'),str) or
                    not re.fullmatch(r'[0-9a-f]{64}',entry['health_source_sha256'])):
                return False
        return any(entry['version'] == version and
                   (entry['commit'].startswith(commit) if short_commit else entry['commit'] == commit)
                   for entry in entries)
    except (OSError,ValueError,KeyError,TypeError):
        return False


def daemon_command(args):
    words = []
    skip = False
    for arg in args[1:]:
        if skip:
            skip = False
            continue
        if arg in ('--profile', '--server-url'):
            skip = True
            continue
        if arg.startswith('-'):
            continue
        words.append(arg)
        if len(words) == 2:
            return words == ['daemon', 'start']
    return False


def idle(h, record):
    if (h.get('pid') != record['pid'] or h.get('profile') != record['profile']
            or h.get('os') != 'darwin' or h.get('status') != 'running'
            or h.get('launched_by') != 'desktop'):
        refuse('Daemon 身份或启动状态不可确认，禁止自动恢复')
    if not approved_protocol(h.get('cli_version'),h.get('cli_commit')):
        version = h.get('cli_version')
        label = version if isinstance(version,str) and re.fullmatch(r'[A-Za-z0-9.+-]{1,40}',version) else '未知'
        refuse('Daemon '+label+' 的恢复接口尚未审查，禁止自动停止',
               '请使用已审查该版本接口的 MPH；等待任务结束不会解除版本限制。')
    for key in COUNTS:
        if type(h.get(key)) is not int or h[key] < 0:
            refuse('Daemon 任务计数缺失或不可识别，禁止自动停止')
        if h[key] != 0:
            refuse('Daemon 存在执行中、等待资源或待上报的任务，禁止自动停止')
    if h.get('has_active_environments') is not False:
        refuse('Daemon 活动环境不为空或状态不可确认，禁止自动停止')
    if h.get('active_tasks') not in (None, []):
        refuse('Daemon 仍报告活动任务，禁止自动停止')
    for key in ('repo_maintenance_active', 'repo_checkout_waiters', 'failed_terminal_report_count'):
        if key in h and (type(h[key]) is not int or h[key] != 0):
            refuse('Daemon 存在维护、等待或失败上报，禁止自动停止')


class MacHost:
    def __init__(self, app, engine):
        self.app = pathlib.Path(app).resolve()
        self.engine = engine
        self.root = pathlib.Path.home() / 'Library/Application Support/MulticaProxyHelper'
        self.profiles = pathlib.Path.home() / '.multica/profiles'
        self.opener = urllib.request.build_opener(urllib.request.ProxyHandler({}), NoRedirect())
        self.events = []

    def run(self, args, **kwargs):
        return subprocess.run(args, check=True, stdout=subprocess.DEVNULL,
                              stderr=subprocess.DEVNULL, timeout=8, **kwargs)

    def proc(self, pid):
        # KERN_PROCARGS2 preserves NUL boundaries, spaces and absent-vs-unreadable env.
        libc = ctypes.CDLL(None, use_errno=True)
        mib = (ctypes.c_int * 3)(1, 49, pid)
        n = ctypes.c_size_t()
        if libc.sysctl(mib, 3, None, ctypes.byref(n), None, 0) or not 4 < n.value < 4_000_000:
            refuse('进程参数与代理环境不可读')
        data = ctypes.create_string_buffer(n.value)
        if libc.sysctl(mib, 3, data, ctypes.byref(n), None, 0):
            refuse('进程已变化或代理环境不可读')
        raw = data.raw[:n.value]
        argc = int.from_bytes(raw[:4], 'little')
        if not 0 < argc < 10000: refuse('进程参数格式未知')
        end = raw.index(b'\0', 4)
        binary = os.fsdecode(raw[4:end])
        pos = end
        while pos < len(raw) and raw[pos] == 0: pos += 1
        fields = raw[pos:].split(b'\0')
        args = [os.fsdecode(x) for x in fields[:argc]]
        env = {}
        visible = False
        for v in fields[argc:]:
            if b'=' in v:
                visible = True
                k, value = v.split(b'=', 1)
                # No tokens, prompts or business data are retained.
                if os.fsdecode(k) in self.engine.KEYS + ['PATH']:
                    env[os.fsdecode(k)] = os.fsdecode(value)
        if not visible: refuse('进程代理环境不可读')
        return binary, args, env

    def snapshot(self):
        raw = subprocess.check_output(['/bin/ps', '-U', str(os.getuid()), '-o',
                                       'pid=,ppid=,lstart=,comm='], text=True, timeout=3)
        rows = []
        for line in raw.splitlines():
            m = re.match(r'^\s*(\d+)\s+(\d+)\s+(.{24})\s+(.*)$', line)
            if not m: refuse('进程清单不可识别')
            rows.append(dict(pid=int(m[1]), parent=int(m[2]), started=m[3], path=m[4]))
        info = plistlib.loads((self.app/'Contents/Info.plist').read_bytes())
        if info.get('CFBundleIdentifier') != 'ai.multica.desktop': refuse('Multica 应用身份不符')
        executable = str(self.app/'Contents/MacOS'/info['CFBundleExecutable'])
        apps, daemons = [], []
        for p in rows:
            path = str(pathlib.Path(p['path']).resolve())
            if path != executable and not (path.startswith(str(self.app)+'/Contents/') and pathlib.Path(path).name == 'multica'):
                continue
            binary, args, env = self.proc(p['pid'])
            p.update(proxy={k: env.get(k) for k in self.engine.KEYS}, path_env=env.get('PATH'))
            if path == executable:
                apps.append(p)
            elif daemon_command(args):
                profile = None
                for i, arg in enumerate(args):
                    if arg == '--profile' and i+1 < len(args): profile = args[i+1]
                    if arg.startswith('--profile='): profile = arg.split('=', 1)[1]
                if not profile or not re.fullmatch(r'[A-Za-z0-9._-]+', profile):
                    refuse('Daemon Profile 不可确认')
                p['profile'] = profile
                daemons.append(p)
        if len(apps) > 1 or len(daemons) > 1:
            refuse('发现多个 Multica/Daemon，无法唯一确定恢复目标')
        descendants = {p['pid'] for p in daemons}
        while True:
            nxt = descendants | {p['pid'] for p in rows if p['parent'] in descendants}
            if nxt == descendants: break
            descendants = nxt
        # Any child is conservative evidence, including unknown future runtime executables.
        children = [p for p in rows if p['parent'] in descendants]
        return {'apps': apps, 'daemons': daemons, 'children': children}

    def port(self, record):
        root = (self.profiles/record['profile']).resolve()
        if root.parent != self.profiles.resolve(): refuse('Profile 路径不安全')
        f = root/'daemon.port'
        if f.is_symlink() or f.stat().st_size > 2048: refuse('Daemon 端口文件不可确认')
        obj = json.loads(f.read_text())
        if obj.get('pid') != record['pid'] or type(obj.get('port')) is not int or not 1024 <= obj['port'] <= 65535:
            refuse('Daemon 端口与进程身份不匹配')
        return obj['port']

    def request(self, record, method, path):
        port = self.port(record)
        owners = subprocess.check_output(['/usr/sbin/lsof', '-nP', '-a', '-p', str(record['pid']),
                                         '-iTCP:'+str(port), '-sTCP:LISTEN', '-Fp'], text=True, timeout=3)
        if 'p'+str(record['pid']) not in owners.splitlines(): refuse('Daemon 监听端口归属不可确认')
        req = urllib.request.Request('http://127.0.0.1:'+str(port)+path, method=method,
                                     data=b'' if method == 'POST' else None)
        with self.opener.open(req, timeout=2) as r:
            if r.status != 200: refuse('官方本地接口未确认成功')
            raw = r.read(262145)
            if len(raw) > 262144: refuse('Daemon 状态响应过大')
            return json.loads(raw)

    def health(self, record):
        h = self.request(record, 'GET', '/health')
        # Do not operate an old server/profile merely because it is the only daemon.
        desktop = pathlib.Path.home()/'.multica/desktop.json'
        target = json.loads(desktop.read_text()).get('apiUrl')
        if not target or h.get('server_url','').rstrip('/') != target.rstrip('/'):
            refuse('Daemon 与当前官方客户端服务配置不同，禁止自动停止')
        return h
    def shutdown(self, record):
        result = self.request(record, 'POST', '/shutdown')
        if result.get('status') != 'shutting down': refuse('Daemon 未确认正常停止请求')
        self.events.append('shutdownAccepted')

    def quit_app(self):
        # Apple Event quit is the supported app exit, with no kill fallback.
        self.run(['/usr/bin/osascript', '-e', 'tell application '+json.dumps(str(self.app))+' to quit'])
        for _ in range(10):
            if not self.snapshot()['apps']: return
            time.sleep(.25)
        refuse('Multica 未正常退出，停止本轮恢复')

    def preflight_replacement(self, record, env):
        info_path = self.app/'Contents/Info.plist'
        raw = info_path.read_bytes()
        info = plistlib.loads(raw)
        binary = self.app/'Contents/Resources/app.asar.unpacked/resources/bin/multica'
        resolved = binary.resolve()
        if (info.get('CFBundleIdentifier') != 'ai.multica.desktop' or
                not str(resolved).startswith(str(self.app)+'/Contents/') or
                not resolved.is_file() or not os.access(resolved,os.X_OK)):
            refuse('替换用官方 CLI 缺失或路径身份不符，停止前检查未通过')
        before = resolved.stat()
        result = subprocess.run([str(binary),'--version'],check=True,text=True,
                                stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,timeout=5)
        match = re.search(r'^multica ([A-Za-z0-9.+-]+) \(commit: ([0-9a-f]{10,40})[,)]',result.stdout)
        if not match or not approved_protocol(match[1],match[2],short_commit=True):
            refuse('待启动的官方 CLI 版本或提交尚未审查，保留现有 Daemon')
        if info.get('CFBundleShortVersionString') != match[1]:
            refuse('官方客户端和内置 CLI 版本不一致，可能仍在更新')
        # Read-only signature verification, never re-sign or alter the official app.
        subprocess.run(['/usr/bin/codesign','--verify','--strict','--deep',str(self.app)],
                       check=True,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,timeout=8)
        token = {'binary':str(resolved),'stat':(before.st_dev,before.st_ino,before.st_size,before.st_mtime_ns),
                 'info_sha256':hashlib.sha256(raw).hexdigest(),'version':match[1],'commit':match[2]}
        self.validate_replacement(token)
        return token

    def validate_replacement(self, token):
        binary = pathlib.Path(token['binary'])
        current = binary.stat()
        actual = (current.st_dev,current.st_ino,current.st_size,current.st_mtime_ns)
        info = (self.app/'Contents/Info.plist').read_bytes()
        if actual != token['stat'] or hashlib.sha256(info).hexdigest() != token['info_sha256']:
            refuse('官方 App/CLI 在恢复期间被更新，停止本轮恢复')

    def mark_attempt(self, record):
        path = self.root/'recovery-state.json'
        now = time.time()
        fingerprint = hashlib.sha256(json.dumps([str(self.app),record['pid'],record['started'],record['profile']]).encode()).hexdigest()
        state = json.loads(path.read_text()) if path.exists() else {}
        if state and now-state.get('time',now) < 300:
            refuse('本轮恢复已尝试，已暂停重复修复以避免重启循环（冷却五分钟）')
        tmp = path.with_suffix('.tmp')
        fd = os.open(tmp, os.O_WRONLY|os.O_CREAT|os.O_TRUNC, 0o600)
        with os.fdopen(fd,'w') as f: json.dump({'time':now,'fingerprint':fingerprint},f)
        os.replace(tmp,path)

    def open_app(self, env):
        args = ['/usr/bin/open','-a',str(self.app)]
        for k in self.engine.KEYS: args += ['--env',k+'='+env[k] if env.get(k) else k]
        self.run(args, env=env)

    def start_daemon(self, record, env):
        # Keep the existing runtime search path; only the proxy policy changes.
        child_env = {k:v for k,v in env.items() if not k.startswith('MULTICA_')}
        child_env['MULTICA_LAUNCHED_BY'] = 'desktop'
        if record.get('path_env'): child_env['PATH'] = record['path_env']
        self.run([str(self.app/'Contents/Resources/app.asar.unpacked/resources/bin/multica'),
                  'daemon','start','--profile',record['profile']], env=child_env)

    def lock(self):
        self.root.mkdir(parents=True,exist_ok=True,mode=0o700)
        file = open(self.root/'recovery.lock','a')
        try: fcntl.flock(file,fcntl.LOCK_EX|fcntl.LOCK_NB)
        except BlockingIOError:
            file.close(); refuse('另一启动或恢复正在进行，请稍候')
        return file


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self,*args,**kwargs): return None


def matches(record, env, keys):
    return all(record['proxy'].get(k) == env.get(k) for k in keys)


def same(record, current):
    return all(record.get(k) == current.get(k) for k in ('pid','started','path','profile'))


def checked(host, record):
    s = host.snapshot()
    if len(s['daemons']) != 1 or not same(record,s['daemons'][0]):
        refuse('Daemon 已被更新或替换，停止本轮恢复')
    if s['children']: refuse('Daemon 仍有 Runtime 或未知子进程，禁止自动停止')
    idle(host.health(record),record)
    return s


def launch(host, env, keys):
    with host.lock():
        s = host.snapshot()
        bad_app = any(not matches(p,env,keys) for p in s['apps'])
        bad = [p for p in s['daemons'] if not matches(p,env,keys)]
        recovered = False
        if bad or bad_app:
            if len(s['daemons']) != 1: refuse('代理环境不匹配且无法确认 Daemon 任务状态')
            record = s['daemons'][0]
            replacement = host.preflight_replacement(record,env)
            # Require a stable idle window and recheck at the side-effect boundary.
            for _ in range(3):
                checked(host,record)
                time.sleep(.4)
            host.mark_attempt(record)
            if bad_app:
                checked(host,record)
                host.validate_replacement(replacement)
                host.quit_app()
                s = host.snapshot()
                if s['apps']: refuse('Multica 仍在退出，停止本轮恢复')
            else: s = host.snapshot()
            if s['daemons']:
                checked(host,record)
                host.validate_replacement(replacement)
                host.shutdown(record)
                for _ in range(20):
                    s = host.snapshot()
                    if not s['daemons']: break
                    if not same(record,s['daemons'][0]): refuse('停止过程中发现新 Daemon，禁止重复修复')
                    time.sleep(.25)
                else: refuse('Daemon 尚未正常退出，停止本轮恢复')
            # Do not open the UI with a half-repaired daemon.
            if host.snapshot()['daemons']: refuse('Daemon 已重新出现，禁止重复启动')
            host.validate_replacement(replacement)
            host.start_daemon(record,env)
            recovered = True
        host.open_app(env)
        for _ in range(32):
            s = host.snapshot()
            if s['apps'] and s['daemons']:
                if any(not matches(p,env,keys) for p in s['apps']+s['daemons']):
                    refuse('新进程代理环境未按预期继承，已停止本轮恢复')
                # A readable health endpoint confirms startup identity, not model connectivity.
                h=host.health(s['daemons'][0])
                if (h.get('pid') == s['daemons'][0]['pid'] and h.get('profile') == s['daemons'][0]['profile'] and h.get('status') == 'running'):
                    return {'ok':True,'recovered':recovered,'events':host.events,
                            'appPID':s['apps'][0]['pid'],'daemonPID':s['daemons'][0]['pid']}
            time.sleep(.25)
        refuse('启动未确认，缺少 Multica/Daemon 就绪状态')
