// Serves the made-up X page as https://x.com to a browser told to look here:  node serve.mjs <folder> <key> <certificate>
import { createServer } from 'node:https';
import { readFileSync } from 'node:fs';
const [folder, key, cert] = process.argv.slice(2);
createServer({ key: readFileSync(key), cert: readFileSync(cert) }, (request, response) => {
  const json = request.url.includes('/graphql/');
  response.setHeader('Content-Type', json ? 'application/json' : 'text/html');
  response.end(readFileSync(`${folder}/${json ? 'TweetDetail.json' : 'x.html'}`));
}).listen(8443, '127.0.0.1');
