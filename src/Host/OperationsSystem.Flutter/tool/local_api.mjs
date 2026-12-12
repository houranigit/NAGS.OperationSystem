import { execFileSync } from 'node:child_process';
import { randomBytes, X509Certificate } from 'node:crypto';
import {
  chmodSync,
  existsSync,
  lstatSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  renameSync,
  rmSync,
  writeFileSync,
} from 'node:fs';
import { request as requestHttp } from 'node:http';
import { createServer } from 'node:https';
import { homedir } from 'node:os';
import { join } from 'node:path';

const host = '127.0.0.1';
const upstreamPort = 5214;
const httpsPort = 5215;
const origin = `https://${host}:${httpsPort}`;
const directory = join(homedir(), 'Library', 'Application Support', 'NAGS Operations Flutter');
const tlsDirectory = join(directory, 'tls');
const definitionsFile = join(directory, 'local-api.json');
const caName = 'local-api-ca.pem';
const caKeyName = 'local-api-ca.key';
const certificateName = 'local-api-server.pem';
const keyName = 'local-api-server.key';
const hopByHop = new Set([
  'connection', 'keep-alive', 'proxy-authenticate', 'proxy-authorization',
  'proxy-connection', 'te', 'trailer', 'transfer-encoding', 'upgrade',
]);

function privateDirectory(path) {
  if (!lstatSync(path).isDirectory()) throw new Error(`Expected a directory at ${path}.`);
  chmodSync(path, 0o700);
}

function createCertificates() {
  const temporary = mkdtempSync(join(directory, '.tls-'));
  try {
    const config = join(temporary, 'openssl.cnf');
    const csr = join(temporary, 'server.csr');
    const ca = join(temporary, caName);
    const caKey = join(temporary, caKeyName);
    const key = join(temporary, keyName);

    writeFileSync(config, `
[req]
distinguished_name = names
[names]
[local_ca]
basicConstraints = critical,CA:TRUE,pathlen:0
keyUsage = critical,keyCertSign,cRLSign
subjectKeyIdentifier = hash
[local_server]
basicConstraints = critical,CA:FALSE
keyUsage = critical,digitalSignature,keyEncipherment
extendedKeyUsage = serverAuth
subjectAltName = IP:${host}
authorityKeyIdentifier = keyid
`);
    execFileSync('openssl', [
      'req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-sha256', '-days', '1095',
      '-config', config, '-extensions', 'local_ca',
      '-subj', '/CN=NAGS Operations Flutter Local Development CA',
      '-keyout', caKey, '-out', ca,
    ], { stdio: 'pipe' });
    execFileSync('openssl', [
      'req', '-new', '-newkey', 'rsa:2048', '-nodes', '-sha256', '-config', config,
      '-subj', `/CN=${host}`, '-keyout', key, '-out', csr,
    ], { stdio: 'pipe' });
    execFileSync('openssl', [
      'x509', '-req', '-sha256', '-days', '365', '-in', csr, '-CA', ca,
      '-CAkey', caKey, '-set_serial', `0x${randomBytes(16).toString('hex')}`,
      '-extfile', config, '-extensions', 'local_server', '-out', join(temporary, certificateName),
    ], { stdio: 'pipe' });
    rmSync(csr);
    rmSync(config);
    try {
      renameSync(temporary, tlsDirectory);
    } catch (error) {
      // Another invocation may have completed the same initialization first.
      if (!['EEXIST', 'ENOTEMPTY'].includes(error.code)) throw error;
    }
  } finally {
    rmSync(temporary, { recursive: true, force: true });
  }
}

function setupCertificates() {
  process.umask(0o077);
  mkdirSync(directory, { recursive: true, mode: 0o700 });
  privateDirectory(directory);
  if (!existsSync(tlsDirectory)) createCertificates();
  privateDirectory(tlsDirectory);

  for (const fileName of [caKeyName, keyName]) {
    const path = join(tlsDirectory, fileName);
    if (!lstatSync(path).isFile()) throw new Error(`Expected a private key file at ${path}.`);
    chmodSync(path, 0o600);
  }
  const ca = new X509Certificate(readFileSync(join(tlsDirectory, caName)));
  const cert = readFileSync(join(tlsDirectory, certificateName));
  const leaf = new X509Certificate(cert);
  const now = Date.now();
  const currentlyValid = (certificate) =>
    Date.parse(certificate.validFrom) <= now && now < Date.parse(certificate.validTo);
  if (!currentlyValid(ca) || !currentlyValid(leaf) ||
      !ca.ca || !leaf.verify(ca.publicKey) || !leaf.checkIP(host)) {
    throw new Error(
      `The local certificates are invalid or expired. Stop the proxy, move ${tlsDirectory} aside, rerun this tool, and rebuild both debug apps with the new local-api.json.`,
    );
  }

  const temporaryDefinitions = `${definitionsFile}.${process.pid}.tmp`;
  const definitions = {
    API_BASE_URL: origin,
    LOCAL_API_CA_DER_BASE64: ca.raw.toString('base64'),
  };
  writeFileSync(temporaryDefinitions, `${JSON.stringify(definitions, null, 2)}\n`, { mode: 0o600 });
  renameSync(temporaryDefinitions, definitionsFile);
  return { cert, key: readFileSync(join(tlsDirectory, keyName)) };
}

function endToEndHeaders(headers) {
  const connectionHeaders = new Set(
    (headers.connection ?? '').split(',').map((header) => header.trim().toLowerCase()),
  );
  return Object.fromEntries(
    Object.entries(headers).filter(([name]) => !hopByHop.has(name) && !connectionHeaders.has(name)),
  );
}

function proxy(incoming, outgoing) {
  const path = incoming.url;
  if (!path?.startsWith('/') || path.startsWith('//')) {
    outgoing.writeHead(400, { 'content-type': 'text/plain; charset=utf-8', connection: 'close' });
    outgoing.end('Use an absolute path on the local Operations API.\n');
    return;
  }

  const headers = endToEndHeaders(incoming.headers);
  headers.host = `${host}:${httpsPort}`;
  delete headers.expect;
  const upstream = requestHttp(
    { hostname: host, port: upstreamPort, method: incoming.method, path, headers },
    (response) => {
      outgoing.writeHead(response.statusCode, endToEndHeaders(response.headers));
      response.on('error', () => outgoing.destroy());
      response.pipe(outgoing);
    },
  );
  upstream.setTimeout(30_000, () => upstream.destroy());
  upstream.on('error', () => {
    if (outgoing.destroyed) return;
    if (outgoing.headersSent) {
      outgoing.destroy();
      return;
    }
    outgoing.writeHead(502, { 'content-type': 'text/plain; charset=utf-8', connection: 'close' });
    outgoing.end(`Check that the local Operations API is running on ${host}:${upstreamPort}.\n`);
  });
  incoming.on('error', () => upstream.destroy());
  outgoing.on('close', () => {
    if (!outgoing.writableFinished) upstream.destroy();
  });
  incoming.pipe(upstream);
}

function proxyAllowedHub(incoming, socket, head) {
  const path = incoming.url;
  const route = path?.split('?', 1)[0];
  if ((route !== '/hubs/mobile-sync' && route !== '/hubs/notifications') ||
      incoming.headers.upgrade?.toLowerCase() !== 'websocket') {
    socket.end('HTTP/1.1 404 Not Found\r\nConnection: close\r\n\r\n');
    return;
  }
  const upstream = requestHttp({
    hostname: host, port: upstreamPort, method: 'GET', path,
    headers: { ...incoming.headers, host: `${host}:${httpsPort}` },
  });
  upstream.setTimeout(10_000, () => upstream.destroy());
  upstream.on('upgrade', (response, peer, pending) => {
    peer.setTimeout(0);
    let upgrade = 'HTTP/1.1 101 Switching Protocols\r\n';
    for (let index = 0; index < response.rawHeaders.length; index += 2) {
      upgrade += `${response.rawHeaders[index]}: ${response.rawHeaders[index + 1]}\r\n`;
    }
    socket.write(`${upgrade}\r\n`);
    if (pending.length) socket.write(pending);
    if (head.length) peer.write(head);
    peer.on('error', () => socket.destroy());
    socket.on('error', () => peer.destroy());
    socket.on('close', () => peer.destroy());
    peer.on('close', () => socket.destroy());
    socket.pipe(peer).pipe(socket);
  });
  upstream.on('response', (response) => {
    response.resume();
    socket.end(`HTTP/1.1 ${response.statusCode} Upstream response\r\nConnection: close\r\n\r\n`);
  });
  upstream.on('error', () => socket.destroy());
  socket.on('error', () => upstream.destroy());
  upstream.end();
}

try {
  const server = createServer(setupCertificates(), proxy);
  server.on('upgrade', proxyAllowedHub);
  server.on('error', (error) => {
    console.error(error.code === 'EADDRINUSE'
      ? `${origin} is already in use. Stop the existing listener to restart the proxy.`
      : `Could not start the local Operations HTTPS proxy (${error.code ?? 'unknown error'}).`);
    process.exitCode = 1;
  });
  server.listen(httpsPort, host, () => {
    console.log(`Local Operations HTTPS proxy running at ${origin}.`);
    console.log(`Flutter defines: ${definitionsFile}`);
    console.log(`Public CA: ${join(tlsDirectory, caName)}`);
  });
} catch (error) {
  console.error(`Could not set up local Operations HTTPS. ${error.message}`);
  process.exitCode = 1;
}
