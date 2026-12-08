"""Sends one request to one Edge instance and reads its slow answer whole, for V21.

Usage: slow.py <ca file> <server name> <address:port> <path>

It connects to the instance's address, not to a name, verifies the certificate for <server name>,
and prints one JSON object: the status, the length of the body that it read, the Content-Length that
the answer announced, and the seconds since the epoch at which it sent the request and at which the
answer ended. Its caller compares the length with the Content-Length, since a connection that breaks
before the announced length still ends the answer.
"""
import json
import socket
import ssl
import sys
import time

# The seconds that one read may wait: Edge passes the answer on in chunks of several KiB, so at the
# stub's 64 bytes a second a read waits about a minute (ticket 24, F3).
TIMEOUT = 150


def main(ca, server_name, address, path):
    host, port = address.rsplit(':', 1)
    context = ssl.create_default_context(cafile=ca)
    # The bed's authority has no key usage extension, which Python's strict checks require and
    # Edge's and Go's verification do not: the chain and the name are still verified.
    context.verify_flags &= ~ssl.VERIFY_X509_STRICT
    start = time.time()
    with socket.create_connection((host, int(port)), timeout=TIMEOUT) as raw:
        with context.wrap_socket(raw, server_hostname=server_name) as conn:
            conn.sendall(f'GET {path} HTTP/1.1\r\nHost: {server_name}\r\nConnection: close\r\n\r\n'.encode())
            answer = b''
            while True:
                chunk = conn.recv(65536)
                if not chunk:
                    break
                answer += chunk
    head, _, body = answer.partition(b'\r\n\r\n')
    lines = head.decode().split('\r\n')
    headers = dict(line.split(': ', 1) for line in lines[1:])
    print(json.dumps({'status': int(lines[0].split(' ')[1]), 'length': len(body),
                      'content_length': int(headers.get('Content-Length', '-1')),
                      'start': start, 'end': time.time()}))


if __name__ == '__main__':
    main(*sys.argv[1:])
