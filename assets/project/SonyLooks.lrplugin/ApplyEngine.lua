local U=dofile(_PLUGIN.path..'/Util.lua')
local T=import 'LrTasks'
local C=dofile(_PLUGIN.path..'/Config.lua')
local E={}
local shell=U.shell
-- A camera DCP normally has no Look. A named creative Look takes precedence.
-- Return true for a default profile, or the style that a camera DCP must match.
local function importProfile(s)
 local profile=s.CameraProfile
 if type(profile)~='string' then return nil end
 local look=s.Look
 if look and type(look)~='table' then return nil end
 local bare=not look or next(look)==nil
 if profile=='Adobe Standard' or profile=='Adobe Color' or profile=='Adobe Monochrome' then
  return bare or look.Name=='Adobe Color' or look.Name=='Adobe Monochrome'
 end
 if bare then
  -- Lightroom uses Camera ST on the A9III for some unrecognized Sony looks.
  if profile=='Camera ST' or profile=='Camera Standard' then return true end
  return profile:match('^Camera (.+)$')
 end
end
local function otherSettings(s)
 local result={}
 for k,v in pairs(s) do if k~='Look' and k~='CameraProfile' then result[k]=v end end
 return U.json(result)
end
function E.run(catalog,photos,automatic)
 if _G.SonyLooksMatching then return nil,'busy' end
 _G.SonyLooksMatching=true
 local ok,rows,logname=T.pcall(function()
  local request={};local byPath={};local before={};local profileAtImport={}
  for _,p in ipairs(photos) do
   local path=p:getRawMetadata('path')
   if path:lower():match('%.arw$') and not p:getRawMetadata('isVirtualCopy') and not byPath[path] then
    local s=p:getDevelopSettings()
    local profile=importProfile(s)
    if not automatic or profile then
     profileAtImport[path]=profile
     request[#request+1]=path;byPath[path]=p;before[path]=s
    end
   end
  end
  if #request==0 then return {},nil end
  _G.SonyLooksRequestCounter=(_G.SonyLooksRequestCounter or 0)+1
  local id=tostring(os.time())..'-'..tostring(_G.SonyLooksRequestCounter)
  local req=U.path.child(U.data,'reports/import-request-'..id..'.json')
  local result=U.path.child(U.data,'reports/import-result-'..id..'.lua')
  local f=assert(io.open(req,'wb'));f:write(U.json(request));f:close()
  local cmd=shell(C.python)..' '..shell(U.path.child(U.root,'core/bridge.py'))..' '..shell(req)..' '..shell(result)..' --allow-recipe-profile'
  if T.execute(U.command(cmd))~=0 then error('SonyLooks metadata helper failed') end
  local matches=assert(loadfile(result))()
  local log='import-match-'..id..'.json'
  local originals={}
  for _,r in ipairs(matches) do
   if r.status=='matched' then
    local profile=profileAtImport[r.path]
    if automatic and profile~=true and profile~=r.capture_style then
     r.status='profile_preserved'
    else
     originals[r.path]=before[r.path]
    end
   end
  end
  if next(originals)==nil then
   U.write(log,{catalog=catalog:getPath(),automatic=automatic,photos=matches})
   return matches,log
  end
  U.write('import-before-'..id..'.json',{catalog=catalog:getPath(),settings=originals})
  catalog:withWriteAccessDo('SonyLooks match imported creator looks',function()
   for _,r in ipairs(matches) do
    if r.status=='matched' then
     local p=byPath[r.path];local s=p:getDevelopSettings()
     if U.json(s)~=U.json(before[r.path]) then
      r.status='changed_during_matching'
     else
      p:applyDevelopSettings(r.settings,'SonyLooks '..r.name)
      r.status='pending';r.before=s
     end
    end
   end
  end)
  -- LRC publishes develop settings after the write transaction has completed.
  T.sleep(1)
  catalog:withWriteAccessDo('Verify SonyLooks profiles',function()
   for _,r in ipairs(matches) do
    if r.status=='pending' then
     r.status,r.after=U.verifyProfile(byPath[r.path],r.before,r.settings)
     r.other_settings_preserved=otherSettings(r.before)==otherSettings(r.after)
     if r.status=='profile_unavailable' then r.reason='Lightroom did not retain the requested profile and RGB table' end
    end
   end
  end)
  U.write(log,{catalog=catalog:getPath(),automatic=automatic,photos=matches})
  return matches,log
 end)
 _G.SonyLooksMatching=false
 if not ok then return nil,tostring(rows) end
 return rows,logname
end
return E
