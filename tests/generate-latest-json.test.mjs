import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {execFileSync} from 'node:child_process';
import {mkdtempSync,writeFileSync,readFileSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join,dirname} from 'node:path';
import {fileURLToPath} from 'node:url';
const script=join(dirname(fileURLToPath(import.meta.url)),'..','scripts','generate-latest-json.mjs');
const repo='later0day/tailremote';
function fixture(v='9.9.9',omit=[]){
 const dir=mkdtempSync(join(tmpdir(),'tr-fork-manifest-'));
 const files=[`TailRemote-${v}-arm64.zip`,`TailRemote-${v}-arm64.dmg`,`TailRemote-${v}-arm64.tar.xz`,`TailRemote-${v}-windows-x64.zip`,`TailRemote-${v}-windows-x64-setup.exe`,`tailremote-${v}-1-x86_64.pkg.tar.zst`,`tailremote_${v}_amd64.deb`,`tailremote_${v}_arm64.deb`];
 for(const f of files)if(!omit.includes(f))writeFileSync(join(dir,f),'fixture:'+f);
 return dir;
}
function run(dir,v='9.9.9',extra=[]){execFileSync(process.execPath,[script,'--version',v,'--repo',repo,'--artifacts-dir',dir,'--output',join(dir,'latest.json'),...extra],{encoding:'utf8',stdio:'pipe'});return JSON.parse(readFileSync(join(dir,'latest.json'),'utf8'));}
test('fork manifest binds identity, every platform, release page and real artifact hashes',()=>{
 const dir=fixture();try{
 const m=run(dir);assert.equal(m.repository,repo);assert.equal(m.channel,'fork');
 assert.equal(m.releaseUrl,'https://github.com/'+repo+'/releases/tag/v9.9.9');
 for(const key of ['macos-arm64','windows-x64-setup','windows-x64','linux-deb-amd64','linux-deb-arm64','linux-arch-x86_64']){
  const a=m.platforms[key];assert.ok(a,key);assert.equal(a.urls.length,1);
  const prefix='https://github.com/'+repo+'/releases/download/v9.9.9/';assert.ok(a.urls[0].startsWith(prefix));
  const f=a.urls[0].slice(prefix.length);assert.equal(a.sha256,createHash('sha256').update(readFileSync(join(dir,f))).digest('hex'));
 }
 assert.ok(!JSON.stringify(m).includes('LewisOrton'));assert.ok(!JSON.stringify(m).includes('dl.tailremote.com'));
 const mac=m.platforms['macos-arm64'];
 assert.equal(mac.xzArm64Sha256,createHash('sha256').update(readFileSync(join(dir,'TailRemote-9.9.9-arm64.tar.xz'))).digest('hex'));
 assert.match(mac.xzArm64Urls[0],/arm64\.tar\.xz$/);
 }finally{rmSync(dir,{recursive:true,force:true});}
});
test('missing Linux or Mac integrity assets fails closed',()=>{
 for(const file of ['tailremote_9.9.9_amd64.deb','TailRemote-9.9.9-arm64.zip']){
  const dir=fixture('9.9.9',[file]);try{assert.throws(()=>run(dir),/Missing release artifacts/);}finally{rmSync(dir,{recursive:true,force:true});}
 }
});
test('rejects upstream, other repositories and any external CDN fallback',()=>{
 const dir=fixture();try{
  for(const r of ['LewisOrton/tailremote','someone/tailremote','later0day/tailremote/../other'])assert.throws(()=>run(dir,'9.9.9',['--repo',r]),/repository/);
  assert.throws(()=>run(dir,'9.9.9',['--r2-base','https://dl.tailremote.com/releases']),/fallback/);
 }finally{rmSync(dir,{recursive:true,force:true});}
});
test('historical fork packages cannot overwrite this newer development source',()=>{
 for(const v of ['2.5.1','2.5.2','2.5.3-rc.1','2.5.3x','2.05.3']){
  const dir=fixture(v);try{assert.throws(()=>run(dir,v),/version/);}finally{rmSync(dir,{recursive:true,force:true});}
 }
 const dir=fixture('2.5.3');try{assert.equal(run(dir,'2.5.3').version,'2.5.3');}finally{rmSync(dir,{recursive:true,force:true});}
});
test('tag must identify the exact manifest version',()=>{
 const dir=fixture();try{assert.throws(()=>run(dir,'9.9.9',['--tag','v9.9.8']),/tag/);}finally{rmSync(dir,{recursive:true,force:true});}
});
