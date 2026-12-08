"""Sends requests to Edge's external listeners as the bed's balancer does, and counts the answers.

Usage: spend.py <ca file> <hostname> <path> <client address> <count> <address:port>=<share>...

The workstation is the balancer's address, which Edge trusts, so each connection starts with a PROXY
protocol header that names <client address>, and Edge counts the request under that client. Of
<count> GET requests for <hostname> and <path>, each instance receives its share of the shares'
total, the last one the rest, each on a TLS connection of its own that verifies the instance's
certificate for <hostname>. The answer is one JSON object, the count of each status by instance.
"""
import collections
import concurrent.futures
import json
import socket
import ssl
import sys

# The connections in flight at once, and the seconds that one request may take.
CONCURRENCY = 16
TIMEOUT = 10


def request(ca, hostname, path, client, address):
    host, port = address.rsplit(':', 1)
    context = ssl.create_default_context(cafile=ca)
    with socket.create_connection((host, int(port)), timeout=TIMEOUT) as raw:
        raw.sendall(f'PROXY TCP4 {client} {host} 40000 443\r\n'.encode())
        with context.wrap_socket(raw, server_hostname=hostname) as conn:
            conn.sendall(f'GET {path} HTTP/1.1\r\nHost: {hostname}\r\nConnection: close\r\n\r\n'.encode())
            status_line = conn.makefile('rb').readline().decode()
    return address, status_line.split(' ')[1]


def main(ca, hostname, path, client, count, *instances):
    shares = [(a, int(s)) for a, s in (i.split('=') for i in instances)]
    total, count = sum(s for _, s in shares), int(count)
    targets = []
    for address, share in shares[:-1]:
        targets += [address] * (count * share // total)
    targets += [shares[-1][0]] * (count - len(targets))
    answers = collections.defaultdict(collections.Counter)
    with concurrent.futures.ThreadPoolExecutor(max_workers=CONCURRENCY) as pool:
        for address, status in pool.map(lambda a: request(ca, hostname, path, client, a), targets):
            answers[address][status] += 1
    json.dump(answers, sys.stdout)


if __name__ == '__main__':
    main(*sys.argv[1:])
