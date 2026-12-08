const { channel } = require('node:diagnostics_channel');

const provider = 'api.deepseek.com';
const relay = '10.0.2.2';
const codeOf = error => typeof error?.code === 'string' && /^[A-Z0-9_]{1,60}$/.test(error.code) ? error.code : 'other';
const note = (stage, code = '') => console.log(`DSH_API_STAGE=${stage}${code ? `:${code}` : ''}`);
const isModel = request => request?.origin === `https://${provider}` && request.path === '/anthropic/v1/messages';

channel('undici:request:create').subscribe(({ request }) => { if (isModel(request)) note('request'); });
channel('undici:proxy:connected').subscribe(() => note('proxy-connected'));
channel('undici:client:connected').subscribe(({ connectParams }) => {
  if (connectParams?.hostname === provider) note('tls-connected');
  else if (connectParams?.hostname === relay) note('relay-connected');
});
channel('undici:client:connectError').subscribe(({ connectParams, error }) => {
  if ([provider, relay].includes(connectParams?.hostname)) note('connect-error', codeOf(error));
});
channel('undici:request:headers').subscribe(({ request, response }) => {
  if (isModel(request) && Number.isInteger(response?.statusCode)) note('http', response.statusCode);
});
channel('undici:request:error').subscribe(({ request, error }) => {
  if (isModel(request)) note('request-error', codeOf(error));
});
