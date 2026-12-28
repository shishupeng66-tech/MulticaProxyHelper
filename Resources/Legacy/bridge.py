"""Thin packaging adapter. Launch/discovery/health logic stays in network_runtime.py."""
import contextlib, hashlib, importlib.util, io, json, pathlib, subprocess, sys
LEGACY_SHA256 = '99560c443d6e690e83f322411d06a247074933fa5695c75f3884d985915596ef'
ORIGINAL_APP = '/Applications/Multica.app'

def load_engine(app, config, resource=None):
    resource = resource or pathlib.Path(__file__).with_name('network_runtime.py')
    if hashlib.sha256(resource.read_bytes()).hexdigest() != LEGACY_SHA256:
        raise RuntimeError('启动核心完整性检查失败；请重新安装本工具。')
    spec = importlib.util.spec_from_file_location('mph_verified_launcher', resource)
    engine = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(engine)
    class Config:
        def exists(self): return True
        def read_text(self): return json.dumps(config)
    engine.CONFIG = Config()
    original_command = engine.command
    def command(args):
        text = original_command(args)
        if args == ['/bin/ps', '-axo', 'pid=,command=']:
            # Adapt only observed executable prefixes; never alter another process's arguments.
            rows = []
            for line in text.splitlines():
                parts = line.strip().split(' ', 1)
                if len(parts) == 2:
                    pid, cmd = parts
                    if cmd == app + '/Contents/MacOS/Multica' or cmd.startswith(app + '/Contents/Resources/app.asar.unpacked/resources/bin/multica daemon start --foreground'):
                        line = pid + ' ' + ORIGINAL_APP + cmd[len(app):]
                rows.append(line)
            text = '\n'.join(rows)
            app_count = sum(line.strip().split(' ', 1)[-1] == ORIGINAL_APP + '/Contents/MacOS/Multica' for line in rows)
            daemon_count = sum(line.strip().split(' ', 1)[-1].startswith(ORIGINAL_APP + '/Contents/Resources/app.asar.unpacked/resources/bin/multica daemon start --foreground') for line in rows)
            if app_count > 1 or daemon_count > 1:
                raise RuntimeError('发现多个 Multica/Daemon 实例，不能安全选择启动目标。请确认任务结束后由信息科清理重复进程；不会自动停止任务。')
        return text
    engine.command = command
    class SubprocessAdapter:
        def __getattr__(self, key): return getattr(subprocess, key)
        def run(self, args, **kwargs):
            args = list(args)
            if args[:3] == ['/usr/bin/open', '-a', ORIGINAL_APP]: args[2] = app
            return subprocess.run(args, **kwargs)
    engine.subprocess = SubprocessAdapter()
    return engine

def execute(request):
    config = request['config']
    engine = load_engine(request.get('app') or ORIGINAL_APP, config)
    if request['operation'] == 'describe':
        env, meta, _ = engine.discover()
        return {'ok': True, 'expected': {k: env[k] for k in engine.KEYS if k in env}, 'source': meta['source']}
    if request['operation'] != 'launch': raise RuntimeError('不支持的操作。')
    # Build 6 extends lifecycle recovery while retaining verified proxy discovery.
    path = pathlib.Path(__file__).with_name('recovery.py')
    spec = importlib.util.spec_from_file_location('mph_recovery', path)
    recovery = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(recovery)
    env, _, _ = engine.discover()
    return recovery.launch(recovery.MacHost(request.get('app') or ORIGINAL_APP, engine), env, engine.KEYS)

def main():
    try:
        request = json.load(sys.stdin)
        result = execute(request)
    except RuntimeError as error:
        result = {'ok': False, 'message': str(error)}
    except Exception:
        result = {'ok': False, 'message': '启动检查未完成；请检查应用及代理状态，可从高级设置查看诊断。'}
    print(json.dumps(result, ensure_ascii=False))
    return 0 if result['ok'] else 1
if __name__ == '__main__': sys.exit(main())
