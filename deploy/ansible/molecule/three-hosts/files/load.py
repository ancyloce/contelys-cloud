"""Sends requests to Edge at a steady rate until a file appears, and counts the answers, for V21.

Usage: load.py <stop file> <ca file> <server name> <path> <host:port>

Each of CONCURRENCY threads sends a GET request for <path> every CONCURRENCY / RATE seconds, so that
the load stays below the limits of Edge's traffic classes, each on a TLS connection of its own to
<host:port> that verifies the certificate for <server name>. The host may be a name, which each
connection resolves again and whose addresses it tries in turn, as a caller does. When <stop file>
exists the threads finish their requests and stop. The answer is one JSON object, the count of each
status, and of each error by its kind.
"""
import collections
import json
import os
import socket
import ssl
import sys
import threading
import time

# The threads that send requests, the requests that they send each second together, below the
# class authentication's 1500 a minute from one address, and the seconds that one request may take.
CONCURRENCY = 4
RATE = 10
TIMEOUT = 10


def request(context, server_name, path, host, port):
    with socket.create_connection((host, port), timeout=TIMEOUT) as raw:
        with context.wrap_socket(raw, server_hostname=server_name) as conn:
            conn.sendall(f'GET {path} HTTP/1.1\r\nHost: {server_name}\r\nConnection: close\r\n\r\n'.encode())
            answer = b''
            while b'\r\n' not in answer:
                chunk = conn.recv(4096)
                if not chunk:
                    break
                answer += chunk
    return answer.split(b' ', 2)[1].decode() if answer.startswith(b'HTTP/1.') else 'no status line'


def main(stop, ca, server_name, path, address):
    host, port = address.rsplit(':', 1)
    context = ssl.create_default_context(cafile=ca)
    # The bed's authority has no key usage extension, which Python's strict checks require and
    # Edge's and Go's verification do not: the chain and the name are still verified.
    context.verify_flags &= ~ssl.VERIFY_X509_STRICT
    counts = collections.Counter()
    lock = threading.Lock()

    def run():
        due = time.monotonic()
        while not os.path.exists(stop):
            due += CONCURRENCY / RATE
            try:
                outcome = request(context, server_name, path, host, int(port))
            except Exception as error:  # every failure is counted by its kind
                outcome = type(error).__name__
            with lock:
                counts[outcome] += 1
            time.sleep(max(0, due - time.monotonic()))

    threads = [threading.Thread(target=run) for _ in range(CONCURRENCY)]
    for thread in threads:
        thread.start()
    for thread in threads:
        thread.join()
    print(json.dumps(counts))


if __name__ == '__main__':
    main(*sys.argv[1:])
