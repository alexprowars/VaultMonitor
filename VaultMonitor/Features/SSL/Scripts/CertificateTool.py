if __name__ == "__main__":
    try:
        delete_certificate(json.load(sys.stdin))
    except (OSError, KeyError, ValueError, TypeError, IndexError, subprocess.TimeoutExpired):
        sys.exit("VM_CERT_CHECK")
