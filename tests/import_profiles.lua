-- Run the plug-in's real bridge and write transaction against in-memory catalog photos.
local plugin,dir=arg[1],arg[2]
_PLUGIN={path=plugin}
local writes=0
local afterRequest,afterApply,beforeWrite
local function runAfterApply()
 local callback=afterApply
 afterApply=nil
 if callback then callback() end
end
local tasks={pcall=pcall,sleep=runAfterApply,startAsyncTask=function(fn) fn() end}
function tasks.execute(cmd)
 local ok=os.execute(cmd)
 if afterRequest then afterRequest();afterRequest=nil end
 return (ok==true or ok==0) and 0 or 1
end
local path={
 child=function(a,b) return a..'/'..b end,
 getStandardFilePath=function() return dir end
}
local realDofile=dofile
-- Both distributable packages have separate default data-directory names.
dofile=function(f)
 if f==plugin..'/Config.lua' then return {python=arg[3],dataDir=dir} end
 return realDofile(f)
end
local messages={}
local catalog={
 getPath=function() return 'test.lrcat' end,
 withWriteAccessDo=function(_,_,act)
  writes=writes+1
  local callback=beforeWrite
  beforeWrite=nil
  if callback then callback() end
  act()
 end
}
function import(name)
 return ({LrTasks=tasks,LrPathUtils=path,LrFileUtils={createAllDirectories=function() end},
  LrApplication={activeCatalog=function() return catalog end},
  LrDialogs={message=function(_,message,level) assert(level~='critical',message);messages[#messages+1]=message end}})[name]
end
local function photo(file,profile,look)
 local p={settings={CameraProfile=profile,Look=look,Exposure2012=0.75,WhiteBalance="As Shot",Temperature=6350,Tint=13},applied=0}
 function p:getRawMetadata(key)
  if key=='path' then return dir..'/'..file..'.ARW' end
  if key=='isVirtualCopy' then return false end
  if key=='copyName' then return self.copyName end
 end
 function p:setRawMetadata(key,value) assert(key=='copyName');self.copyName=value end
 function p:getDevelopSettings()
  local s={};for k,v in pairs(self.settings) do s[k]=v end;return s
 end
 function p:applyDevelopSettings(s)
  for k,v in pairs(s) do self.settings[k]=v end
  self.applied=self.applied+1
 end
 return p
end
local engine=dofile(plugin..'/ApplyEngine.lua')
if arg[4]=='verify' then
 local function otherLook(digest)
  return {Name='My look',UUID='A0000000000000000000000000000001',Parameters={RGBTable=digest}}
 end
 local function dropTable(p)
  local requested=p.settings.Look
  p.settings.Look={Name=requested.Name,UUID=requested.UUID,Parameters={}}
 end
 local p=photo('lucid_cyan','Camera ST',nil)
 afterApply=function() p.settings.Look=otherLook(p.settings.Look.Parameters.RGBTable) end
 local rows=assert(engine.run(catalog,{p},true))
 assert(rows[1].status=='changed_during_matching' and p.settings.Look.Name=='My look',
  'A different look sharing the requested RGBTable was counted as applied')

 local originalLook={Name='Adobe Color'}
 p=photo('lucid_cyan','Adobe Standard',originalLook)
 afterApply=function()
  dropTable(p)
  p.settings.Exposure2012=1.5
 end
 rows=assert(engine.run(catalog,{p},true))
 assert(rows[1].status=='profile_unavailable' and p.settings.CameraProfile=='Adobe Standard')
 assert(p.settings.Look==originalLook and p.settings.Exposure2012==1.5)

 p=photo('lucid_cyan','Camera ST',nil)
 afterApply=function()
  dropTable(p)
  beforeWrite=function() p.settings.Look=otherLook('another-table') end
 end
 rows=assert(engine.run(catalog,{p},true))
 assert(rows[1].status=='changed_during_matching' and p.settings.Look.Name=='My look',
  'Rollback replaced a profile selected while the write lock was pending')
 return
end
if arg[4]=='copies' then
 local master=photo('lucid_cyan','Camera ST',nil)
 local copy
 function catalog:getTargetPhotos() return {master} end
 function catalog:setSelectedPhotos() end
 function catalog:createVirtualCopies(name)
  copy=photo('lucid_cyan',master.settings.CameraProfile,master.settings.Look)
  copy.settings=master:getDevelopSettings()
  copy.copyName=name
  return {copy}
 end
 afterApply=function()
  local look=copy.settings.Look
  copy.settings.Look={Name=look.Name,UUID=look.UUID,Parameters={}}
  copy.settings.Exposure2012=1.5
  copy.settings.WhiteBalance='Custom'
 end
 dofile(plugin..'/Match.lua')
 assert(copy.settings.CameraProfile=='Camera ST' and not next(copy.settings.Look or {}))
 assert(copy.settings.Exposure2012==1.5 and copy.settings.WhiteBalance=='Custom',
  'Rolling back an unavailable look erased edits on the virtual copy')
 assert(copy.copyName~='澄青' and messages[#messages]:find('0张',1,true))
 afterApply=function() master.settings.Exposure2012=2 end
 dofile(plugin..'/Match.lua')
 assert(copy.settings.Look.Name=='澄青' and copy.copyName=='澄青' and master.settings.Exposure2012==2,
  'Editing the master invalidated a correctly matched virtual copy')
 assert(copy.settings.Exposure2012==0.75 and not master.settings.Look and messages[#messages]:find('1张',1,true))
 afterApply=function() copy.settings.CameraProfile='Camera VV' end
 dofile(plugin..'/Match.lua')
 assert(copy.settings.CameraProfile=='Camera VV' and messages[#messages]:find('0张',1,true),
  'The virtual copy with the wrong base profile was counted as applied')
 return
end
local function check(file,base,look,expected,automatic)
 local p=photo(file,base,look)
 local oldWrites=writes
 local rows,err=engine.run(catalog,{p},automatic~=false)
 assert(rows,err)
 if expected then
  assert(p.applied==1 and p.settings.Look.Name==expected,file..' '..base)
  assert(rows[1].status=='applied' and rows[1].other_settings_preserved)
 else
  assert(p.applied==0 and p.settings.CameraProfile==base and p.settings.Look==look,file..' '..base)
  assert(writes==oldWrites)
 end
 assert(p.settings.Exposure2012==0.75 and p.settings.WhiteBalance=="As Shot")
 assert(p.settings.Temperature==6350 and p.settings.Tint==13)
end
check('lucid_cyan','Camera ST',nil,'澄青')
check('urban_stroll','Camera ST',{},'都市漫游')
check('cinematic_life','Camera FL2',nil,'电影人生')
check('light_seeker','Camera BW',nil,'追光者')
check('lucid_cyan','Adobe Standard',{Name='Adobe Color'},'澄青')
check('standard','Camera ST',nil,nil)
check('wrong_model','Camera ST',nil,nil)
check('lucid_cyan','Camera VV',nil,nil)
check('lucid_cyan','Camera ST',{Name='Another Look'},nil)
check('lucid_cyan','A9III Native Linear Base v1',{Name='澄青'},nil)
check('lucid_cyan','Camera VV',nil,'澄青',false)
local p=photo('lucid_cyan','Camera ST',nil)
afterRequest=function() p.settings.Exposure2012=1 end
local rows=assert(engine.run(catalog,{p},true))
assert(rows[1].status=='changed_during_matching' and p.applied==0 and p.settings.Exposure2012==1)
