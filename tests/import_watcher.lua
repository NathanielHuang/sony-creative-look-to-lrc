-- Drive the real import watcher through catalog polls without launching Lightroom.
local plugin=arg[1]
_PLUGIN={path=plugin}
local function photo(id)
 local p={localIdentifier=id}
 function p:getRawMetadata(key)
  if key=='path' then return id..'.ARW' end
  if key=='isVirtualCopy' then return false end
 end
 return p
end
local existing,good,offline=photo('existing'),photo('good'),photo('offline')
local function scenario(alwaysFails)
 local tick,calls=0,0
 local attempts={}
 local catalog={getPath=function() return 'test.lrcat' end}
 function catalog:getAllPhotos()
  if tick==0 then return {existing} end
  return {existing,good,offline}
 end
 local tasks={pcall=pcall,startAsyncTask=function(f) f() end}
 function tasks.sleep()
  tick=tick+1
  if tick>=10 then _G.SonyLooksAutoGeneration=nil end
 end
 local prefs={autoImportEnabled=true}
 function import(name)
  return ({LrTasks=tasks,LrApplication={activeCatalog=function() return catalog end},
   LrPrefs={prefsForPlugin=function() return prefs end}})[name]
 end
 local engine={}
 function engine.run(_,batch)
  calls=calls+1
  if calls==1 then return nil,'busy' end
  for _,p in ipairs(batch) do
   assert(p~=existing,'Watcher processed an existing catalog photo')
   attempts[p]=(attempts[p] or 0)+1
  end
  if calls==2 or alwaysFails then return nil,'Temporary helper error' end
  local rows={}
  for _,p in ipairs(batch) do
   rows[#rows+1]={path=p:getRawMetadata('path'),status=p==good and 'applied' or 'error'}
  end
  return rows,'test-report'
 end
 local realDofile=dofile
 dofile=function(f)
  if f==plugin..'/ApplyEngine.lua' then return engine end
  if f==plugin..'/Util.lua' then return {write=function() end} end
  return realDofile(f)
 end
 os.time=function() return tick*5 end
 _G.SonyLooksAutoRunning=false
 dofile(plugin..'/AutoStart.lua')
 dofile=realDofile
 assert(attempts[good]==(alwaysFails and 3 or 2) and attempts[offline]==3,
  'Batch failure dropped a new import or exceeded three attempts')
end
scenario(false)
scenario(true)
