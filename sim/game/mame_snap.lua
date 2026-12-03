-- SNAPS="f1 f2 ..."  ACTS="port:mask:from:to:pattern ..." pattern: hold | blink (frame%16<8)
local frames, last = {}, 0
for f in string.gmatch(os.getenv("SNAPS") or "", "%d+") do f=tonumber(f); frames[f]=true; if f>last then last=f end end
local acts = {}
for p, m, a, b, pat in string.gmatch(os.getenv("ACTS") or "", "([^%s:]+):(%d+):(%d+):(%d+):(%a+)") do
  table.insert(acts, {port=":"..p, mask=tonumber(m), from=tonumber(a), to=tonumber(b), pat=pat})
end
local n = 0
local function field(port, mask)
  for _, f in pairs(manager.machine.ioport.ports[port].fields) do if f.mask == mask then return f end end
end
emu.register_frame_done(function()
  n = n + 1
  for _, a in ipairs(acts) do
    local on = n >= a.from and n < a.to
    if a.pat == "blink" then on = on and (n % 16) < 8 end
    field(a.port, a.mask):set_value(on and 1 or 0)
  end
  if frames[n] then manager.machine.video:snapshot() end
  if n >= last then manager.machine:exit() end
end)
