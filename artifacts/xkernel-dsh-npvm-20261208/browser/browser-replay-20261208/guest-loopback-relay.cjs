const net = require('node:net');

const server = net.createServer({ allowHalfOpen: true }, incoming => {
  const upstream = net.createConnection({ host: '127.0.0.1', port: 3090, allowHalfOpen: true });
  const destroy = () => {
    incoming.destroy();
    upstream.destroy();
  };
  incoming.on('error', destroy);
  upstream.on('error', destroy);
  incoming.on('close', () => upstream.destroy());
  upstream.on('close', () => incoming.destroy());
  incoming.setTimeout(90000, destroy);
  upstream.setTimeout(90000, destroy);
  incoming.pipe(upstream);
  upstream.pipe(incoming);
});

server.maxConnections = 32;
server.listen(3091, '10.0.2.15', () => console.log('GUEST_WEB_RELAY_READY'));
