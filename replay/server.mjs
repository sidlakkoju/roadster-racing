// node server.mjs PORT : serves this folder and appends each result to results.jsonl
import http from 'node:http'; import fs from 'node:fs'; import zlib from 'node:zlib'; const dir=new URL('.',import.meta.url).pathname;
http.createServer((q,s)=>{const u=new URL(q.url,'http://x').pathname;if(q.method==='POST'){let b='';q.on('data',d=>b+=d).on('end',()=>{fs.appendFileSync(dir+'results.jsonl',b+'\n');console.log(b);s.end('ok');});return;}
if(u==='/'){s.setHeader('content-type','text/html');return s.end(fs.readFileSync(dir+'index.html'));}if(u==='/shaders.json'){s.setHeader('content-type','application/json');return s.end(zlib.gunzipSync(fs.readFileSync(dir+'shaders.json.gz')));}s.statusCode=404;s.end();}).listen(+process.argv[2],'127.0.0.1',()=>console.log('serving'));
