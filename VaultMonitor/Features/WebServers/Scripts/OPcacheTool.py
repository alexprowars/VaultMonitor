"""Use the selected live PHP-FPM instance. No HTTP endpoint or public status file."""
import json
import os
import shutil
import subprocess
import sys
import tempfile


def cache_request(req):
    version = req["version"]
    if PHP_VERSION.fullmatch(version) and req["action"] == "targets":
        return php_targets(version)
    if not PHP_VERSION.fullmatch(version) or req["action"] not in ("status", "reset"):
        sys.exit("VM_CACHE_POOL")
    matches = [t for t in php_targets(version) if t["name"] == req["pool"] and t["endpoint"] == req["endpoint"]]
    if len(matches) != 1 or matches[0]["live"] is False:
        sys.exit("VM_CACHE_POOL")
    target = matches[0]["endpoint"].removeprefix("unix:")
    client = shutil.which("cgi-fcgi")
    if not client:
        sys.exit("VM_CACHE_CLIENT")
    # Keep the PHP probe outside the web root and away from systemd PrivateTmp.
    # No user input is interpolated into PHP. Only the selected PHP version may reset.
    probe = r"""<?php
    header('Content-Type: application/json');
    if (PHP_SAPI !== 'fpm-fcgi' || (PHP_MAJOR_VERSION.'.'.PHP_MINOR_VERSION) !== $_SERVER['VM_VERSION']) {
        exit('{"mismatch":true}');
    }
    $s = function_exists('opcache_get_status') ? @opcache_get_status(false) : false;
    if (!$s) { exit('{"enabled":false}'); }
    $m = $s['memory_usage'];
    $v = $s['opcache_statistics'];
    echo json_encode(['enabled'=>true,'used'=>$m['used_memory'],'free'=>$m['free_memory'],
        'wasted'=>$m['wasted_memory'],'scripts'=>$v['num_cached_scripts'],'keys'=>$v['num_cached_keys'],
        'capacity'=>$v['max_cached_keys'],'hits'=>$v['hits'],'misses'=>$v['misses'],
        'ratio'=>$v['opcache_hit_rate'],'full'=>$s['cache_full'],'pending'=>$s['restart_pending'],
        'reset'=>VM_RESET]);
    """
    operation = "(function_exists('opcache_reset') && @opcache_reset())" if req["action"] == "reset" else "false"
    with tempfile.NamedTemporaryFile(dir="/run", prefix=".vm-opcache-", suffix=".php", mode="w") as script:
        script.write(probe.replace("VM_RESET", operation))
        script.flush()
        os.fchmod(script.fileno(), 0o644)
        result = subprocess.run([client, "-bind", "-connect", target], timeout=6, capture_output=True,
                                input=b"", env=dict(SCRIPT_FILENAME=script.name, SCRIPT_NAME="/opcache.php",
                                                   REQUEST_METHOD="GET", SERVER_PROTOCOL="HTTP/1.1",
                                                   GATEWAY_INTERFACE="CGI/1.1", VM_VERSION=version))
    body = result.stdout.partition(b"\r\n\r\n")[2]
    data = json.loads(body)
    if result.returncode or data.get("mismatch"):
        sys.exit("VM_CACHE_POOL")
    if req["action"] == "reset" and data.get("reset") is not True:
        sys.exit("VM_CACHE_DISABLED")
    return data


if __name__ == "__main__":
    try:
        print(json.dumps(cache_request(json.load(sys.stdin))))
    except PermissionError:
        sys.exit("VM_CACHE_PERMISSION")
    except (ValueError, KeyError, TypeError, OSError, subprocess.TimeoutExpired):
        sys.exit("VM_CACHE_PROBE")
