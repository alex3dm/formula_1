"""Process diagnostics shared by verification entry points; no silent engine errors."""
import re
import argparse
from datetime import datetime, timezone
import os
from pathlib import Path
import shutil
import subprocess
import sys

REQUIRED_GODOT_SUITES = (
    'import', 'vehicle', 'cameras', 'integration',
    'race_records', 'race_store', 'race_route', 'race_session',
    'race_drive', 'race_menu', 'race_app', 'race_flow',
    'tv_input',
    'tv_menu',
    'tv_keyboard',
    'tv_app',
    'tv_rendering',
    'touch_input',
    'touch_state',
    'touch_ui',
    'touch_menu',
    'touch_app',
    'track_loading',
    'track_menu',
    'track_app',
    'multitrack_routes',
)


def check_process(returncode: int, stdout: str, stderr: str) -> list[str]:
    errors=[]
    if returncode!=0:
        errors.append(f'Process exited with {returncode}')
    pattern=re.compile(r'(SCRIPT ERROR|Parse Error|^\s*ERROR:|Import failed|Failed loading resource)',re.IGNORECASE)
    for line in (stdout+'\n'+stderr).splitlines():
        if pattern.search(line):
            errors.append(line.strip())
    return errors


def run_logged_process(command, *, cwd, log, timeout):
    """Preserve live child output even if a broken engine script never exits."""
    with Path(log).open('w') as output:
        try:
            result=subprocess.run(command,cwd=cwd,stdout=output,stderr=subprocess.STDOUT,text=True,timeout=timeout)
            code=result.returncode
        except subprocess.TimeoutExpired:
            output.write(f'\nPROCESS: timeout after {timeout} wall seconds\n')
            code=124
        except OSError as exc:
            output.write('\nPROCESS: '+str(exc)+'\n')
            code=1
    return subprocess.CompletedProcess(command,code,Path(log).read_text(),'')


def check_test_result(kind, returncode, stdout, stderr, *, required_suites=()):
    errors=check_process(returncode,stdout,stderr)
    text=stdout+'\n'+stderr
    patterns={
        'python':r'Ran (\d+) tests? in ',
        'blender':r'BLENDER TESTS: PASSED \((\d+) tests\)',
        'godot':r'GODOT TESTS: PASSED \((\d+) checks\)',
    }
    found=re.search(patterns[kind],text)
    if not found or int(found[1])==0:
        errors.append(kind+': missing success/count marker or zero checks')
    if kind=='python' and not re.search(r'^OK(?:\s|$)',text,re.MULTILINE):
        errors.append('Python did not report OK')
    if re.search(r'(TESTS: FAILED|^FAILED\b)',text,re.MULTILINE):
        errors.append('Test failure marker present')
    for name in required_suites:
        match=re.search(r'SUITE '+re.escape(name)+r': PASSED \((\d+) checks\)',text)
        if not match or int(match[1])==0:
            errors.append('Missing or empty required suite: '+name)
    return errors


def _project_source_files(root):
    """Mirror the editor's explicit ignore markers, not generated vendor trees."""
    for directory, folders, names in os.walk(root):
        folders[:] = sorted(p for p in folders if p not in {'.godot', '.backups'})
        if '.gdignore' in names:
            folders.clear()
            continue
        for name in sorted(names):
            yield Path(directory)/name


def resource_path_errors(root):
    """Validate component spelling, not Path.exists on case-folding filesystems."""
    root=Path(root)
    errors=[]
    extensions={'.gd','.tscn','.tres','.godot','.json','.import'}
    for source in _project_source_files(root):
        if not source.is_file() or source.suffix not in extensions:
            continue
        if source.suffix=='.import':
            # Generated import metadata points at res://.godot/...; the cache
            # is intentionally absent from a clean checkout and created by
            # the separate Godot import step.
            continue
        text=source.read_text(encoding='utf-8')
        if re.search(r'(/Users/|/home/|(?<![A-Za-z])[A-Za-z]:[\\/])',text):
            errors.append(str(source.relative_to(root))+': host-absolute path')
        for value in re.findall(r'''["']res://([^"'\r\n]*)["']''',text):
            current=root
            for component in value.split('/'):
                if component in {'','.'}:
                    continue
                if component=='..' or not current.is_dir() or component not in {p.name for p in current.iterdir()}:
                    errors.append(str(source.relative_to(root))+': missing/exact-case mismatch: res://'+value)
                    break
                current=current/component
    return errors


def _engine(variable, executable, mac_path):
    value=os.environ.get(variable) or shutil.which(executable)
    if not value and sys.platform=='darwin' and Path(mac_path).is_file():
        value=mac_path
    if not value or not Path(value).is_file():
        raise FileNotFoundError(f'{variable}: executable unavailable; set an absolute {variable} path')
    return value


def main(argv=None):
    parser=argparse.ArgumentParser(description='Automatic checks only; real GPU visual/600s benchmark are separate.')
    parser.add_argument('--all',action='store_true',required=True)
    parser.parse_args(argv)
    root=Path(__file__).resolve().parents[1]
    try:
        blender=_engine('BLENDER','blender','/Applications/Blender.app/Contents/MacOS/Blender')
        godot=_engine('GODOT','godot','/Applications/Godot.app/Contents/MacOS/Godot')
    except FileNotFoundError as exc:
        print('VERIFICATION: FAILED — '+str(exc),file=sys.stderr)
        return 1
    paths=resource_path_errors(root/'godot')
    if paths:
        print('\n'.join(paths),file=sys.stderr)
        return 1
    modules=['tests.'+p.stem for p in sorted((root/'tests').glob('test_*.py'))]
    if not modules:
        print('VERIFICATION: FAILED — zero root Python test modules',file=sys.stderr)
        return 1
    log_dir=root/'.verification'/datetime.now(timezone.utc).strftime('%Y%m%dT%H%M%S%fZ')
    log_dir.mkdir(parents=True)
    # Cold exports reopen the full Monza payload, and Blender tests rebuild its dense verges.
    steps=[('python',[sys.executable,'-m','unittest',*modules,'-v'],360),
           ('blender',[blender,'--background','--factory-startup','--python-exit-code','1','--python','tools/blender/run_tests.py'],360),
           ('import',[godot,'--headless','--path','godot','--import'],120),
           ('godot',[godot,'--headless','--fixed-fps','60','--path','godot','--script','res://tests/run_all.gd','--','--suite','all'],600)]
    for name,command,timeout in steps:
        try:
            result=run_logged_process(command,cwd=root,log=log_dir/(name+'.log'),timeout=timeout)
        except (OSError,subprocess.TimeoutExpired) as exc:
            print('VERIFICATION: FAILED — '+name+': '+str(exc),file=sys.stderr)
            return 1
        errors=check_process(result.returncode,result.stdout,result.stderr) if name=='import' else check_test_result(
            name,result.returncode,result.stdout,result.stderr,
            required_suites=REQUIRED_GODOT_SUITES if name=='godot' else [])
        if errors:
            print('VERIFICATION: FAILED — '+name+'\n'+'\n'.join(errors)+'\nLogs: '+str(log_dir),file=sys.stderr)
            return 1
        print(name+': PASSED; '+str(log_dir/(name+'.log')),flush=True)
    print('VERIFICATION: PASSED (automatic checks; visual/GPU benchmark not implied)')
    return 0


if __name__=='__main__':
    raise SystemExit(main())
