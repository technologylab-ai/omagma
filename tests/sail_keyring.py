"""Verify Sail device enrollment on the temporary Secret Service from Linux CI."""
import argparse
import json
import os
from pathlib import Path
import re
import subprocess as sp


def run(binary, root):
    root = root.resolve(strict=True)
    env = dict(PATH=os.defpath, LANG='C.UTF-8', HOME=str(root),
               XDG_CACHE_HOME=str(root / 'cache'), XDG_STATE_HOME=str(root / 'state'),
               DBUS_SESSION_BUS_ADDRESS=os.environ['DBUS_SESSION_BUS_ADDRESS'])
    # Use only the three directories created for the disposable test service.
    for key, leaf in (('XDG_CONFIG_HOME', 'config'), ('XDG_DATA_HOME', 'data'), ('XDG_RUNTIME_DIR', 'run')):
        directory = Path(os.environ[key]).resolve(strict=True)
        if directory != root / leaf or directory.stat().st_mode & 0o077:
            raise SystemExit('Run this test in the isolated CI Secret Service.')
        env[key] = str(directory)
    config = root / 'config' / 'sail.json'

    def public_key(account, origin):
        config.write_text(json.dumps(dict(accounts=[dict(provider='sail', address=account, sailOrigin=origin)])))
        config.chmod(0o600)
        result = sp.run([binary, 'sail', 'pair', '--config', config, '--account', account], cwd=root,
                        env=env, stdin=sp.DEVNULL, capture_output=True, timeout=30)
        assert result.returncode == 0, (result.returncode, result.stderr[:240])
        frame = json.loads(result.stdout)
        assert frame['ok'] and frame['account'] == account
        data = frame['data']
        assert set(data) == {'publicKey', 'origin', 'steps'} and data['origin'] == origin
        assert re.fullmatch('[a-f0-9]{64}', data['publicKey'])
        return data['publicKey']

    first = 'https://mail.example.test'
    second = 'https://other.example.test'
    alice = 'alex@example.test'
    key = public_key(alice, first)
    assert len({key, public_key(alice, second), public_key('sam@example.test', first)}) == 3
    assert public_key(alice, first) == key
    assert not list(root.rglob('*.token'))
    print('Sail pairing reused the key across processes and separated accounts and origins on a disposable Secret Service.')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--binary', required=True, type=Path)
    parser.add_argument('--isolated-service', required=True, type=Path)
    args = parser.parse_args()
    run(args.binary.resolve(strict=True), args.isolated_service)
