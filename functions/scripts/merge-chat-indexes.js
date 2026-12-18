'use strict';
// Run from the Flutter project root. Preserve unrelated indexes and configuration.
const fs=require('node:fs'),path=require('node:path');
function mergeIndexes(root=process.cwd()) {
  const configPath=path.join(root,'firebase.json');
  if(!fs.existsSync(configPath))throw Error('Run this command from your Flutter project folder containing firebase.json.');
  const config=JSON.parse(fs.readFileSync(configPath,'utf8'));
  if(Array.isArray(config.firestore))throw Error('Multiple Firestore configurations found. Merge firestore.indexes.chat.json into the (default) database indexes manually.');
  const target=path.resolve(root,config.firestore?.indexes||'firestore.indexes.json');
  const additions=JSON.parse(fs.readFileSync(path.join(root,'firestore.indexes.chat.json'),'utf8'));
  const current=fs.existsSync(target)?JSON.parse(fs.readFileSync(target,'utf8')):{indexes:[],fieldOverrides:[]};
  if(!Array.isArray(current.indexes)||!Array.isArray(additions.indexes))throw Error('Invalid indexes file. No files changed.');
  const key=i=>JSON.stringify([i.collectionGroup,i.queryScope||'COLLECTION',i.fields]);
  const known=new Set(current.indexes.map(key));
  const added=additions.indexes.filter(i=>!known.has(key(i)));
  const suffix='.backup-'+new Date().toISOString().replace(/[:.]/g,'-');
  if(added.length){
    if(fs.existsSync(target))fs.copyFileSync(target,target+suffix);
    current.indexes.push(...added);fs.writeFileSync(target,JSON.stringify(current,null,2)+'\n');
  }
  if(!config.firestore?.indexes){
    fs.copyFileSync(configPath,configPath+suffix);
    config.firestore={...(config.firestore||{}),indexes:path.relative(root,target).split(path.sep).join('/')};
    fs.writeFileSync(configPath,JSON.stringify(config,null,2)+'\n');
  }
  return {added:added.length,target};
}
module.exports={mergeIndexes};
if(require.main===module){try{const result=mergeIndexes();console.log(`Merged ${result.added} missing indexes into ${result.target}. Existing entries were preserved.`);}catch(e){console.error(e.message);process.exitCode=1;}}
