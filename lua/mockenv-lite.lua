local SILENT = false
local unpack_ = table.unpack or unpack
local pack = function(...)
return { n = select("#", ...), ... }
end
local M = {}
local function new_signal()
local sig = { _listeners = {}, _conns = {}, _seq = 0 }
function sig:Connect(fn)
if type(fn) ~= "function" then
error("Connect expects a function", 2)
end
self._seq = self._seq + 1
local id = self._seq
self._listeners[id] = fn
local conn = { Connected = true }
conn.Disconnect = function()
if not conn.Connected then
return false
end
conn.Connected = false
sig._listeners[id] = nil
sig._conns[id] = nil
return true
end
self._conns[id] = conn
return conn
end
function sig:DisconnectAll()
local n = 0
for id, conn in pairs(self._conns) do
if conn.Connected ~= false then
conn.Connected = false
n = n + 1
end
self._conns[id] = nil
end
for id in pairs(self._listeners) do
self._listeners[id] = nil
end
return n
end
function sig:Count()
local n = 0
for _ in pairs(self._listeners) do
n = n + 1
end
return n
end
function sig:Fire(...)
local ids = {}
for id in pairs(self._listeners) do
ids[#ids + 1] = id
end
table.sort(ids)
local fired, errs = 0, {}
for i = 1, #ids do
local fn = self._listeners[ids[i]]
if fn ~= nil then
fired = fired + 1
local ok, err = pcall(fn, ...)
if not ok then
errs[#errs + 1] = err
end
end
end
return fired, errs
end
return sig
end
M.new_signal = new_signal
local STATE = setmetatable({}, { __mode = "k" })
local inst_methods = {}
local inst_mt = {}
local function detach_child(parent, child)
local pst = STATE[parent]
if pst == nil then
return false
end
local c = pst.children
for i = 1, #c do
if c[i] == child then
table.remove(c, i)
return true
end
end
return false
end
local function report_signal_errs(env, errs)
if errs ~= nil then
for i = 1, #errs do
env.errors[#env.errors + 1] = { stage = "signal", err = errs[i] }
end
end
end
local function find_child_direct(inst, name)
local c = STATE[inst].children
for i = 1, #c do
if c[i].Name == name then
return c[i]
end
end
return nil
end
function inst_mt.__index(self, k)
local st = STATE[self]
if st == nil then
error("instance is not initialized", 2)
end
if k == "Changed" then
return st.changed
end
if k == "ChildAdded" then
return st.child_added
end
if k == "ChildRemoved" then
return st.child_removed
end
local m = inst_methods[k]
if m ~= nil then
return m
end
return st.props[k]
end
function inst_mt.__newindex(self, k, v)
if type(k) ~= "string" then
error("instance property key must be a string", 2)
end
if k == "Changed" then
error("Changed is read-only", 2)
end
if string.sub(k, 1, 1) == "_" then
error("internal key is read-only: " .. k, 2)
end
local st = STATE[self]
if st == nil then
error("instance is not initialized", 2)
end
if st.destroyed then
error("attempted to set property on a destroyed instance: " .. k, 2)
end
if k == "Parent" then
if v ~= nil then
if type(v) ~= "table" or STATE[v] == nil then
error("Parent must be an Instance or nil, got " .. type(v), 2)
end
local vst_probe = STATE[v]
if vst_probe.destroyed then
error("attempted to parent to a destroyed instance", 2)
end
if v == self then
error("attempted to set an instance's parent to itself", 2)
end
local walk = STATE[v].props.Parent
while walk ~= nil do
if walk == self then
error("attempted to parent an instance to its own descendant", 2)
end
walk = STATE[walk].props.Parent
end
end
local old = st.props.Parent
if old == v then
return
end
if old ~= nil then
detach_child(old, self)
end
st.props.Parent = v
if v ~= nil then
local vst = STATE[v]
vst.children[#vst.children + 1] = self
end
if old ~= nil then
local _, errs_r = STATE[old].child_removed:Fire(self)
report_signal_errs(st.env, errs_r)
end
if v ~= nil then
local _, errs_a = STATE[v].child_added:Fire(self)
report_signal_errs(st.env, errs_a)
end
local sig = st.signals.Parent
if sig ~= nil then
local _, errs_s = sig:Fire(v, old)
report_signal_errs(st.env, errs_s)
end
local _, errs_c = st.changed:Fire("Parent")
report_signal_errs(st.env, errs_c)
return
end
local old = st.props[k]
if old == v then
return
end
st.props[k] = v
local sig = st.signals[k]
if sig ~= nil then
local _, errs = sig:Fire(v, old)
report_signal_errs(st.env, errs)
end
local _, errs = st.changed:Fire(k)
report_signal_errs(st.env, errs)
end
function inst_methods:GetPropertyChangedSignal(prop)
if type(prop) ~= "string" or prop == "" then
error("GetPropertyChangedSignal expects a non-empty string", 2)
end
local st = STATE[self]
local sig = st.signals[prop]
if sig == nil then
sig = new_signal()
st.signals[prop] = sig
end
return sig
end
local CLASS_ANCESTORS = {
Part = { "BasePart", "PVInstance", "Instance" },
MeshPart = { "BasePart", "PVInstance", "Instance" },
WedgePart = { "BasePart", "PVInstance", "Instance" },
TrussPart = { "BasePart", "PVInstance", "Instance" },
SpawnLocation = { "BasePart", "PVInstance", "Instance" },
Folder = { "Instance" },
Model = { "PVInstance", "Instance" },
Workspace = { "Model", "PVInstance", "Instance" },
Player = { "Instance" },
Script = { "LuaSourceContainer", "Instance" },
LocalScript = { "LuaSourceContainer", "Instance" },
ModuleScript = { "LuaSourceContainer", "Instance" },
ScreenGui = { "LayerCollector", "GuiBase2d", "GuiBase", "Instance" },
TextLabel = { "GuiObject", "GuiBase2d", "GuiBase", "Instance" },
TextButton = { "GuiButton", "GuiObject", "GuiBase2d", "GuiBase", "Instance" },
ImageButton = { "GuiButton", "GuiObject", "GuiBase2d", "GuiBase", "Instance" },
TextBox = { "GuiObject", "GuiBase2d", "GuiBase", "Instance" },
ImageLabel = { "GuiObject", "GuiBase2d", "GuiBase", "Instance" },
Frame = { "GuiObject", "GuiBase2d", "GuiBase", "Instance" },
ScrollingFrame = { "GuiObject", "GuiBase2d", "GuiBase", "Instance" },
LayerCollector = { "GuiBase2d", "GuiBase", "Instance" },
BillboardGui = { "LayerCollector", "GuiBase2d", "GuiBase", "Instance" },
SurfaceGui = { "LayerCollector", "GuiBase2d", "GuiBase", "Instance" },
BackpackItem = { "Instance" },
Tool = { "BackpackItem", "Instance" },
}
function inst_methods:IsA(class_name)
if type(class_name) ~= "string" then
error("IsA expects a string", 2)
end
local cls = STATE[self].props.ClassName
if class_name == cls or class_name == "Instance" then
return true
end
local chain = CLASS_ANCESTORS[cls]
if chain == nil then
return false
end
for i = 1, #chain do
if chain[i] == class_name then
return true
end
end
return false
end
function inst_methods:Destroy()
local st = STATE[self]
if st.destroyed then
return nil
end
st.destroyed = true
local snapshot = {}
for i = 1, #st.children do
snapshot[i] = st.children[i]
end
for i = 1, #snapshot do
inst_methods.Destroy(snapshot[i])
end
local parent = st.props.Parent
if parent ~= nil then
detach_child(parent, self)
st.props.Parent = nil
local pst = STATE[parent]
if pst ~= nil then
local _, errs = pst.child_removed:Fire(self)
report_signal_errs(st.env, errs)
end
end
for _, sig in pairs(st.signals) do
sig:DisconnectAll()
end
st.changed:DisconnectAll()
st.child_added:DisconnectAll()
st.child_removed:DisconnectAll()
return nil
end
function inst_methods:IsDestroyed()
return STATE[self].destroyed == true
end
function inst_methods:GetChildren()
local st = STATE[self]
local out = {}
for i = 1, #st.children do
out[i] = st.children[i]
end
return out
end
function inst_methods:GetDescendants()
local out = {}
local function walk(inst)
local kids = STATE[inst].children
for i = 1, #kids do
local c = kids[i]
out[#out + 1] = c
walk(c)
end
end
walk(self)
return out
end
function inst_methods:FindFirstChild(name, recursive)
if type(name) ~= "string" or name == "" then
error("FindFirstChild expects a non-empty string", 2)
end
local found = find_child_direct(self, name)
if found ~= nil or not recursive then
return found
end
local kids = STATE[self].children
for i = 1, #kids do
local r = inst_methods.FindFirstChild(kids[i], name, true)
if r ~= nil then
return r
end
end
return nil
end
function inst_methods:FindFirstChildOfClass(class_name)
if type(class_name) ~= "string" or class_name == "" then
error("FindFirstChildOfClass expects a non-empty string", 2)
end
local kids = STATE[self].children
for i = 1, #kids do
if kids[i].ClassName == class_name then
return kids[i]
end
end
return nil
end
function inst_methods:WaitForChild(name, timeout)
if type(name) ~= "string" or name == "" then
error("WaitForChild expects a non-empty string", 2)
end
if timeout ~= nil and (type(timeout) ~= "number" or timeout ~= timeout or timeout < 0) then
error("WaitForChild timeout must be a non-negative number", 2)
end
local st = STATE[self]
if st == nil then
error("instance is not initialized", 2)
end
local found = find_child_direct(self, name)
if found ~= nil then
return found
end
st.env:flush()
found = find_child_direct(self, name)
if found ~= nil then
return found
end
if timeout ~= nil then
return nil
end
error("WaitForChild: '" .. name .. "' not found (mock 不会挂起等待)", 2)
end
function inst_methods:GetFullName()
local names = {}
local cur = self
while cur ~= nil do
local st = STATE[cur]
names[#names + 1] = st.props.Name
cur = st.props.Parent
end
local out = {}
for i = #names, 1, -1 do
out[#out + 1] = names[i]
end
return table.concat(out, ".")
end
function inst_methods:IsDescendantOf(ancestor)
if type(ancestor) ~= "table" or STATE[ancestor] == nil then
error("IsDescendantOf expects an Instance", 2)
end
local cur = STATE[self].props.Parent
while cur ~= nil do
if cur == ancestor then
return true
end
cur = STATE[cur].props.Parent
end
return false
end
function M.new(opts)
if opts ~= nil and type(opts) ~= "table" then
error("opts must be a table", 2)
end
opts = opts or {}
if opts.gc_limit ~= nil then
if type(opts.gc_limit) ~= "number" or opts.gc_limit < 1 or opts.gc_limit % 1 ~= 0 then
error("opts.gc_limit must be a positive integer", 2)
end
end
if opts.on_instance ~= nil and type(opts.on_instance) ~= "function" then
error("opts.on_instance must be a function", 2)
end
if opts.tick_base ~= nil and type(opts.tick_base) ~= "number" then
error("opts.tick_base must be a number", 2)
end
local env = {}
env.requests = {}   -- { {method, url, request_body, status, body, error}, ... }
env.errors = {}     -- { {stage, url?, err}, ... }
env.instances = {}
env._routes = {}
env._queue = {}
env._head = 0       -- 队列读指针（已消费的条数）
env._gc = {}
env.on_instance = opts.on_instance
env.now = 0
env.tick_base = opts.tick_base or 1700000000
env._delays = {}    -- { {due, fn, args}, ... } 按 due 升序
env._keys = {}      -- UserInputService 按键状态
env.clipboard = nil
env.clipboard_writes = 0
env.services = {}
env._hooks = {}     -- proxy -> 当前生效函数
env._hook_orig = setmetatable({}, { __mode = "k" }) -- proxy -> 原始函数
env._mthooks = {}   -- hookmetamethod 的记录 { mt, name, old }，reset 时倒序还原
env._flushing = false -- flush 重入护栏（队列任务里再调 task.wait/flush 时不递归）
env._in_delays = false -- run_due_delays 重入护栏
env._advancing = false -- advance 重入护栏（回调里再调 advance 直接报错）
env.delay_budget = 10000 -- 单次 run_due_delays 最多执行多少个到期延迟（防自续期死循环）
env.delays_truncated = false -- 最近一次 run_due_delays 是否因撞 delay_budget 停手（每次进 run_due_delays 先清零）
env.gc_truncated = false -- 上一次 getgc 是否撞到上限
env.gc_limit = opts.gc_limit or 50000 -- getgc 最多收多少个表（默认 50000，可调小来测截断）
local shared = {}
env.shared = shared
local function hookable(fn)
local proxy
proxy = function(...)
local cur = env._hooks[proxy]
if cur == nil then
return fn(...)
end
return cur(...)
end
env._hook_orig[proxy] = fn
return proxy
end
local function dispatch(method, url, body)
if type(url) ~= "string" or url == "" then
error("mock_env: url must be a non-empty string", 2)
end
local entry = { method = method, url = url, request_body = body }
env.requests[#env.requests + 1] = entry
for i = 1, #env._routes do
local r = env._routes[i]
if string.find(url, r.pattern, 1, true) then
local ok, res = pcall(r.handler, url, method, body)
if not ok then
entry.error = res
env.errors[#env.errors + 1] = { stage = "http", url = url, err = res }
error("mock_env: handler failed for " .. url .. ": " .. tostring(res), 2)
end
local status, resp_body
if type(res) == "string" then
status, resp_body = 200, res
elseif type(res) == "table" then
status = res.status or 200
resp_body = res.body
if type(resp_body) ~= "string" then
error("mock_env: handler result.body must be a string", 2)
end
else
error("mock_env: handler must return a string or {status=..., body=...}", 2)
end
entry.status = status
entry.body = resp_body
return resp_body, status
end
end
env.errors[#env.errors + 1] = { stage = "http", url = url, err = "no route" }
error("mock_env: no route for " .. tostring(method) .. " " .. url, 2)
end
function env:route(pattern, handler)
if type(pattern) ~= "string" or pattern == "" then
error("route pattern must be a non-empty string", 2)
end
if type(handler) ~= "function" then
error("route handler must be a function", 2)
end
self._routes[#self._routes + 1] = { pattern = pattern, handler = handler }
return #self._routes
end
env.game = {
HttpGet = hookable(function(_, u) return (dispatch("GET", u, nil)) end),
HttpGetAsync = hookable(function(_, u) return (dispatch("GET", u, nil)) end),
HttpPost = hookable(function(_, u, b) return (dispatch("POST", u, b)) end),
HttpPostAsync = hookable(function(_, u, b) return (dispatch("POST", u, b)) end),
}
env.HttpService = {
GetAsync = hookable(function(_, u) return (dispatch("GET", u, nil)) end),
PostAsync = hookable(function(_, u, b) return (dispatch("POST", u, b)) end),
RequestAsync = hookable(function(_, o)
if type(o) ~= "table" then
error("RequestAsync expects an options table", 2)
end
local b, s = dispatch(o.Method or "GET", o.Url, o.Body)
return {
Success = s >= 200 and s < 400,
StatusCode = s,
Body = b,
Headers = {},
}
end),
}
env.Instance = {}
local env_inst_mt = {}
for k, v in pairs(inst_mt) do
env_inst_mt[k] = v
end
env._inst_mt = env_inst_mt
local function make_instance(class_name, internal)
local inst = setmetatable({}, env_inst_mt)
STATE[inst] = {
props = { ClassName = class_name, Name = class_name, Text = "", Parent = nil },
signals = {},
changed = new_signal(),
child_added = new_signal(),
child_removed = new_signal(),
children = {},
destroyed = false,
env = env,
internal = internal == true,
}
if not internal then
env.instances[#env.instances + 1] = inst
end
return inst
end
env.Instance.new = hookable(function(class_name)
if type(class_name) ~= "string" or class_name == "" then
error("Instance.new expects a non-empty class name", 2)
end
local inst = make_instance(class_name, false)
if env.on_instance ~= nil then
env.on_instance(inst)
end
return inst
end)
local function spawn(fn, ...)
if type(fn) ~= "function" then
error("task.spawn expects a function", 2)
end
env._queue[#env._queue + 1] = { fn = fn, args = pack(...) }
return nil
end
env.task = { spawn = spawn, defer = spawn }
local function compact_queue(q, head)
if head >= #q then
return {}, 0
end
local out = {}
for i = head + 1, #q do
out[#out + 1] = q[i]
end
return out, 0
end
function env:flush(limit)
local unlimited = limit == nil
if not unlimited then
if type(limit) ~= "number" or limit ~= limit or limit < 0 or limit % 1 ~= 0 then
error("flush limit must be a non-negative integer", 2)
end
end
if self._flushing then
return 0
end
self._flushing = true
local q = self._queue
local ran = 0
while (unlimited or ran < limit) and self._queue == q and self._head < #q do
self._head = self._head + 1
local item = q[self._head]
ran = ran + 1
local ok, err = pcall(item.fn, unpack_(item.args, 1, item.args.n))
if not ok then
self.errors[#self.errors + 1] = { stage = "task", err = err }
end
end
if self._queue == q and (self._head >= #q or self._head >= 64) then
self._queue, self._head = compact_queue(q, self._head)
end
self._flushing = false
return ran
end
function env:pending()
return #self._queue - self._head
end
env.getgenv = function()
return shared
end
local DIRECT_SERVICES = {
Players = true,
Workspace = true,
ReplicatedStorage = true,
RunService = true,
UserInputService = true,
}
local service_creators = {}
service_creators.Workspace = function()
local ws = make_instance("Workspace", true)
env.workspace = ws
return ws
end
service_creators.ReplicatedStorage = function()
return make_instance("ReplicatedStorage", true)
end
service_creators.Players = function()
local svc = {
_service = "Players",
PlayerAdded = new_signal(),
PlayerRemoving = new_signal(),
}
local lp = make_instance("Player", true)
lp.Name = "LocalPlayer"
lp.UserId = 1
lp.DisplayName = "LocalPlayer"
svc.LocalPlayer = lp
function svc:GetPlayers()
return { lp }
end
function svc:GetPlayerFromCharacter(char)
local cur = char
while cur ~= nil do
if cur == lp then
return lp
end
local st = STATE[cur]
if st == nil then
return nil
end
cur = st.props.Parent
end
return nil
end
return svc
end
service_creators.RunService = function()
local svc = {
_service = "RunService",
Heartbeat = new_signal(),
RenderStepped = new_signal(),
Stepped = new_signal(),
_bound = {},
}
function svc:IsClient()
return true
end
function svc:IsServer()
return false
end
function svc:IsStudio()
return false
end
function svc:IsRunning()
return true
end
function svc:BindToRenderStep(name, prio, fn)
if type(name) ~= "string" or name == "" then
error("BindToRenderStep expects a non-empty name", 2)
end
if type(fn) ~= "function" then
error("BindToRenderStep expects a function", 2)
end
self._bind_seq = (self._bind_seq or 0) + 1
self._bound[#self._bound + 1] = {
name = name,
prio = tonumber(prio) or 0,
fn = fn,
seq = self._bind_seq, -- 同 prio 时按绑定顺序排（table.sort 本身不稳定）
}
return nil
end
function svc:UnbindFromRenderStep(name)
local out = {}
for i = 1, #self._bound do
if self._bound[i].name ~= name then
out[#out + 1] = self._bound[i]
end
end
self._bound = out
return nil
end
return svc
end
service_creators.UserInputService = function()
local svc = {
_service = "UserInputService",
InputBegan = new_signal(),
InputEnded = new_signal(),
InputChanged = new_signal(),
MouseEnabled = true,
TouchEnabled = false,
KeyboardEnabled = true,
}
function svc:IsKeyDown(key)
return env._keys[key] == true
end
function svc:GetFocusedTextBox()
return nil
end
return svc
end
function env:get_service(name)
local svc = self.services[name]
if svc ~= nil then
return svc
end
local maker = service_creators[name]
if maker ~= nil then
svc = maker()
else
svc = { _service = name, Name = name, _stub = true }
end
self.services[name] = svc
return svc
end
function env:register_service(name, service)
if type(name) ~= "string" or name == "" then
error("register_service expects a non-empty string", 2)
end
if service == nil then
error("register_service expects a service object", 2)
end
self.services[name] = service
return service
end
function env.game:GetService(name)
if type(name) ~= "string" or name == "" then
error("GetService expects a non-empty string", 2)
end
return env:get_service(name)
end
setmetatable(env.game, {
__index = function(_, k)
if type(k) == "string" and DIRECT_SERVICES[k] then
return env:get_service(k)
end
return nil
end,
})
function env:press_key(key, down)
if key == nil then
error("press_key expects a key", 2)
end
down = down ~= false
if down then
env._keys[key] = true
else
env._keys[key] = nil
end
local svc = env:get_service("UserInputService")
local input = { KeyCode = key, UserInputType = "Keyboard" }
local _, errs
if down then
_, errs = svc.InputBegan:Fire(input, false)
else
_, errs = svc.InputEnded:Fire(input, false)
end
report_signal_errs(env, errs)
return input
end
local function insert_delay(due, fn, args)
local list = env._delays
local pos = #list + 1
for i = 1, #list do
if list[i].due > due then
pos = i
break
end
end
table.insert(list, pos, { due = due, fn = fn, args = args })
end
local function run_due_delays()
if env._in_delays then
return 0
end
local budget = env.delay_budget
if type(budget) ~= "number" or budget < 0 or budget % 1 ~= 0 then
error("delay_budget must be a non-negative integer", 2)
end
env._in_delays = true
env.delays_truncated = false -- 每次重算：只反映最近一次是否被预算截下
local list = env._delays
local ran = 0
while #list > 0 and list[1].due <= env.now and ran < budget and env._delays == list do
local item = table.remove(list, 1)
ran = ran + 1
local ok, err = pcall(item.fn, unpack_(item.args, 1, item.args.n))
if not ok then
env.errors[#env.errors + 1] = { stage = "task", err = err }
end
end
if env._delays == list and #list > 0 and list[1].due <= env.now then
env.delays_truncated = true
end
env._in_delays = false
return ran
end
local function task_wait(t)
if t == nil then
t = 1 / 60
end
if type(t) ~= "number" or t ~= t or t < 0 then
error("task.wait expects a non-negative number", 2)
end
env.now = env.now + t
run_due_delays()
env:flush()
return t
end
local function task_delay(t, fn, ...)
if type(t) ~= "number" or t ~= t or t < 0 then
error("task.delay expects a non-negative number", 2)
end
if type(fn) ~= "function" then
error("task.delay expects a function", 2)
end
insert_delay(env.now + t, fn, pack(...))
return nil
end
local function tick_fn()
return env.tick_base + env.now
end
env.task.wait = hookable(task_wait)
env.task.delay = hookable(task_delay)
env.wait = env.task.wait
env.tick = hookable(tick_fn)
env.os = {
time = function()
return math.floor(env.tick_base + env.now)
end,
clock = function()
return env.now
end,
}
function env:advance(dt)
if type(dt) ~= "number" or dt ~= dt or dt < 0 then
error("advance expects a non-negative number", 2)
end
if self._advancing then
error("advance cannot be called during advance", 2)
end
self._advancing = true
local ok, res = pcall(function()
self.now = self.now + dt
local ran = run_due_delays()
local rs = self.services.RunService
if rs ~= nil then
local _, errs1 = rs.RenderStepped:Fire(dt)
report_signal_errs(self, errs1)
if #rs._bound > 0 then
local steps = {}
for i = 1, #rs._bound do
steps[i] = rs._bound[i]
end
table.sort(steps, function(a, b)
if a.prio ~= b.prio then
return a.prio < b.prio
end
return a.seq < b.seq
end)
for i = 1, #steps do
local ok2, err = pcall(steps[i].fn, dt)
if not ok2 then
self.errors[#self.errors + 1] = { stage = "signal", err = err }
end
end
end
local _, errs3 = rs.Stepped:Fire(dt)
report_signal_errs(self, errs3)
local _, errs2 = rs.Heartbeat:Fire(dt)
report_signal_errs(self, errs2)
end
self:flush()
return ran
end)
self._advancing = false
if not ok then
error(res, 0)
end
return res
end
function env:track(obj)
if type(obj) ~= "table" then
error("track expects a table", 2)
end
for i = 1, #self._gc do
if self._gc[i] == obj then
return false
end
end
self._gc[#self._gc + 1] = obj
return true
end
local function scan_tables(roots, limit)
local out, seen, queue = {}, {}, {}
local truncated = false
local function push(v)
if type(v) ~= "table" or seen[v] then
return
end
seen[v] = true
queue[#queue + 1] = v
end
for i = 1, #roots do
local r = roots[i]
if type(r) == "table" then
for _, v in next, r do
push(v)
end
end
end
local head = 1
while head <= #queue do
if #out >= limit then
truncated = true
break
end
local t = queue[head]
head = head + 1
out[#out + 1] = t
for k, v in next, t do
if type(k) == "table" then
push(k)
end
if type(v) == "table" then
push(v)
end
end
end
return out, truncated
end
env.getgc = hookable(function()
local out, truncated = scan_tables({ env.shared, env.instances, env._gc }, env.gc_limit)
env.gc_truncated = truncated
return out
end)
function env.hookfunction(target, hook)
if type(target) ~= "function" then
error("hookfunction expects a function target", 2)
end
if type(hook) ~= "function" then
error("hookfunction expects a function hook", 2)
end
if env._hook_orig[target] == nil then
error("hookfunction: target is not a hookable mock API function", 2)
end
local old = env._hooks[target]
if old == nil then
old = env._hook_orig[target]
end
env._hooks[target] = hook
return old
end
function env.restorefunction(fn)
if type(fn) ~= "function" then
return false
end
if env._hook_orig[fn] ~= nil then
if env._hooks[fn] == nil then
return false
end
env._hooks[fn] = nil
return true
end
for proxy in pairs(env._hook_orig) do
if env._hooks[proxy] == fn then
env._hooks[proxy] = nil
return true
end
end
return false
end
function env.getrawmetatable(obj)
if obj == nil then
error("getrawmetatable expects an object", 2)
end
return getmetatable(obj)
end
function env.hookmetamethod(obj, name, hook)
if obj == nil then
error("hookmetamethod expects an object", 2)
end
if type(name) ~= "string" or name == "" then
error("hookmetamethod expects a metamethod name", 2)
end
if type(hook) ~= "function" then
error("hookmetamethod expects a function", 2)
end
local mt = getmetatable(obj)
if type(mt) ~= "table" then
error("hookmetamethod: object has no metatable", 2)
end
local old = mt[name]
mt[name] = hook
env._mthooks[#env._mthooks + 1] = { mt = mt, name = name, old = old }
return old
end
env.setclipboard = hookable(function(text)
env.clipboard = text
env.clipboard_writes = env.clipboard_writes + 1
return nil
end)
env.globals = {
game = env.game,
workspace = env:get_service("Workspace"),
Instance = env.Instance,
task = env.task,
wait = env.wait,
tick = env.tick,
os = env.os,
getgenv = env.getgenv,
getgc = env.getgc,
hookfunction = env.hookfunction,
hookmetamethod = env.hookmetamethod,
getrawmetatable = env.getrawmetatable,
restorefunction = env.restorefunction,
setclipboard = env.setclipboard,
}
function env:reset()
self.requests = {}
self.errors = {}
self.instances = {}
self._queue = {}
self._head = 0
self._gc = {}
self._delays = {}
self._hooks = {}
self._keys = {}
self.gc_truncated = false
self.delays_truncated = false
self.clipboard = nil
self.now = 0
local function clear_signal(sig)
if type(sig) == "table" and type(sig.DisconnectAll) == "function" then
sig:DisconnectAll()
end
end
local function clear_instance_signals(inst)
local st = STATE[inst]
if st == nil then
return
end
for _, sig in pairs(st.signals) do
clear_signal(sig)
end
clear_signal(st.changed)
clear_signal(st.child_added)
clear_signal(st.child_removed)
end
for _, svc in pairs(self.services) do
if type(svc) == "table" then
if STATE[svc] ~= nil then
clear_instance_signals(svc)
else
for _, v in pairs(svc) do
if type(v) == "table" then
if STATE[v] ~= nil then
clear_instance_signals(v)
else
clear_signal(v)
end
end
end
end
end
end
local rs = self.services.RunService
if rs ~= nil and rs._bound ~= nil then
rs._bound = {}
end
for i = #self._mthooks, 1, -1 do
local h = self._mthooks[i]
h.mt[h.name] = h.old
end
self._mthooks = {}
for k in pairs(shared) do
shared[k] = nil
end
return self
end
return env
end
local text_impl = {}
text_impl.MAX_LEN = 400
local function escape_pattern(s)
return (string.gsub(s, "([%^%$%(%)%%%.%[%]%*%+%-%?])", "%%%1"))
end
local function escape_replacement(s)
return (string.gsub(s, "%%", "%%%%"))
end
function text_impl.compile(dict)
if type(dict) ~= "table" then
error("dictionary must be a table", 2)
end
local items = {}
for i = 1, #dict do
local entry = dict[i]
if type(entry) ~= "table" or type(entry[1]) ~= "string" or type(entry[2]) ~= "string" then
error(string.format("invalid dictionary entry at index %d", i), 2)
end
if #entry[1] == 0 then
error(string.format("invalid dictionary entry at index %d: empty source", i), 2)
end
items[i] = {
src = entry[1],
dst = entry[2],
alpha = string.match(entry[1], "^%a+$") ~= nil,
order = i,
}
end
table.sort(items, function(a, b)
if #a.src ~= #b.src then
return #a.src > #b.src
end
return a.order < b.order
end)
for i = 1, #items do
items[i].pattern = escape_pattern(items[i].src)
items[i].repl = escape_replacement(items[i].dst)
end
return { __compiled = true, items = items }
end
function text_impl.replace(text, compiled)
if type(text) ~= "string" then
return text
end
if #text == 0 or #text > text_impl.MAX_LEN then
return text
end
if type(compiled) ~= "table" or compiled.__compiled ~= true then
compiled = text_impl.compile(compiled or {})
end
local out = text
for i = 1, #compiled.items do
local it = compiled.items[i]
if string.find(out, it.src, 1, true) then
if it.alpha then
out = string.gsub(out, "%f[%a]" .. it.pattern .. "s?%f[%A]", it.repl)
else
out = string.gsub(out, it.pattern, it.repl)
end
end
end
return out
end
M.text = text_impl
local guard_impl = {}
local guard_state = setmetatable({}, { __mode = "k" })
local function guard_check_obj(obj)
local t = type(obj)
if t ~= "table" and t ~= "userdata" then
error("guard object must be a table or userdata, got " .. t, 3)
end
end
local function guard_check_key(key)
if key == nil then
error("guard key must not be nil", 3)
end
end
local function guard_bucket(obj)
local b = guard_state[obj]
if b == nil then
b = {}
guard_state[obj] = b
end
return b
end
function guard_impl.is_busy(obj, key)
guard_check_obj(obj)
guard_check_key(key)
local b = guard_state[obj]
return b ~= nil and b[key] == true
end
function guard_impl.acquire(obj, key)
guard_check_obj(obj)
guard_check_key(key)
if guard_impl.is_busy(obj, key) then
return false
end
guard_bucket(obj)[key] = true
return true
end
function guard_impl.release(obj, key)
guard_check_obj(obj)
guard_check_key(key)
local b = guard_state[obj]
if b ~= nil then
b[key] = nil
if next(b) == nil then
guard_state[obj] = nil
end
end
end
function guard_impl.run(obj, key, fn, ...)
guard_check_obj(obj)
guard_check_key(key)
if type(fn) ~= "function" then
error("fn must be a function", 2)
end
if not guard_impl.acquire(obj, key) then
return nil, "busy"
end
local results = pack(pcall(fn, ...))
guard_impl.release(obj, key)
if not results[1] then
return false, results[2]
end
return true, unpack_(results, 2, results.n)
end
function guard_impl.wrap(obj, key, fn)
if type(fn) ~= "function" then
error("fn must be a function", 2)
end
return function(...)
return guard_impl.run(obj, key, fn, ...)
end
end
M.guard = guard_impl
local sched_impl = {}
local Scheduler = {}
Scheduler.__index = Scheduler
function sched_impl.new(opts)
opts = opts or {}
local period = opts.period or 8
if type(period) ~= "number" or period < 1 or period % 1 ~= 0 then
error("period must be a positive integer", 2)
end
if opts.on_tick ~= nil and type(opts.on_tick) ~= "function" then
error("on_tick must be a function", 2)
end
local self = setmetatable({ count = 0, period = period, tasks = {} }, Scheduler)
if opts.on_tick ~= nil then
self:add(opts.on_tick, 1)
end
return self
end
function Scheduler:add(fn, every)
if type(fn) ~= "function" then
error("handler must be a function", 2)
end
every = every or self.period
if type(every) ~= "number" or every < 1 or every % 1 ~= 0 then
error("every must be a positive integer", 2)
end
self.tasks[#self.tasks + 1] = { fn = fn, every = every, fired = 0, last_error = nil }
return #self.tasks
end
function Scheduler:step()
self.count = self.count + 1
local fired = 0
for i = 1, #self.tasks do
local task = self.tasks[i]
if self.count % task.every == 0 then
fired = fired + 1
task.fired = task.fired + 1
local ok, err = pcall(task.fn, self.count, task.fired)
if not ok then
task.last_error = err
else
task.last_error = nil
end
end
end
return self.count, fired
end
function Scheduler:run(n)
if n == nil then
n = self.period
end
if type(n) ~= "number" or n < 0 or n % 1 ~= 0 then
error("n must be a non-negative integer", 2)
end
local total = 0
for _ = 1, n do
local _, fired = self:step()
total = total + fired
end
return self.count, total
end
function Scheduler:reset()
self.count = 0
for i = 1, #self.tasks do
self.tasks[i].fired = 0
self.tasks[i].last_error = nil
end
end
M.sched = sched_impl
function M.demo()
local dict = text_impl.compile({
{ "Free Mode", "自由模式" },
{ "Free", "空闲" },
})
local env = M.new()
env:route("https://mock.local/api/state", function()
return '{"tier":"free","ok":true}'
end)
local hook_calls = 0
env.on_instance = function(inst)
if inst.ClassName ~= "TextLabel" then
return
end
inst:GetPropertyChangedSignal("Text"):Connect(function(new_text)
local ok, out = guard_impl.run(inst, "text", function()
local t = text_impl.replace(new_text, dict)
if t ~= new_text then
inst.Text = t
end
return t
end)
if ok then
hook_calls = hook_calls + 1
inst.Translated = out
end
end)
end
local body = env.game:HttpGet("https://mock.local/api/state")
local lib = { flag = false, set_flag = function(self) self.flag = true end }
env:track(lib)
local label = env.Instance.new("TextLabel")
label.Text = "Free Mode"
local scans = 0
local sch = sched_impl.new({ period = 8 })
sch:add(function()
local hits = 0
for _, obj in ipairs(env.getgc()) do
if type(obj) == "table" and type(obj.set_flag) == "function" then
obj:set_flag()
hits = hits + 1
end
end
scans = scans + 1
env.task.spawn(function()
env.last_scan_hits = hits
end)
end)
sch:run(24)
env:flush()
return {
body = body,
label_text = label.Text,
label_translated = label.Translated,
hook_calls = hook_calls,
scans = scans,
last_scan_hits = env.last_scan_hits,
flag = lib.flag,
pending = env:pending(),
errors = #env.errors,
}
end
function M.run_tests()
local pass, fail = 0, 0
local function check(name, cond, detail)
if cond then
pass = pass + 1
print("PASS " .. name)
else
fail = fail + 1
print("FAIL " .. name .. (detail ~= nil and (" :: " .. tostring(detail)) or ""))
end
end
local function eq(name, got, want)
check(name, got == want, string.format("got=%s want=%s", tostring(got), tostring(want)))
end
local function raises(fn)
local ok, err = pcall(fn)
return (not ok), tostring(err)
end
do
local env = M.new()
check("env/fields", type(env.game) == "table" and type(env.HttpService) == "table"
and type(env.Instance) == "table" and type(env.task) == "table"
and type(env.getgenv) == "function" and type(env.getgc) == "function")
eq("route/index", env:route("https://mock.local/a", function() return "A" end), 1)
env:route("https://mock.local/post", function()
return { status = 201, body = "created" }
end)
eq("http/get_body", env.game:HttpGet("https://mock.local/a"), "A")
eq("http/get_logged", #env.requests, 1)
eq("http/log_method", env.requests[1].method, "GET")
eq("http/get_substring", env.game:HttpGet("https://mock.local/a?x=1"), "A")
eq("http/getasync", env.game:HttpGetAsync("https://mock.local/a"), "A")
eq("http/post_body", env.game:HttpPost("https://mock.local/post", "p=1"), "created")
eq("http/post_status", env.requests[#env.requests].status, 201)
eq("http/request_body_logged", env.requests[#env.requests].request_body, "p=1")
eq("http/resp_body_logged", env.requests[#env.requests].body, "created")
env:route("https://mock.local/a?x=1", function() return "SPECIAL" end)
eq("route/first_match_wins", env.game:HttpGet("https://mock.local/a?x=1"), "A")
local seen = {}
env:route("https://mock.local/echo", function(u, m, b)
seen = { u, m, b }
return "ok"
end)
env.game:HttpPost("https://mock.local/echo", "hello")
eq("handler/url", seen[1], "https://mock.local/echo")
eq("handler/method", seen[2], "POST")
eq("handler/body", seen[3], "hello")
local before = #env.errors
local ok, err = raises(function() env.game:HttpGet("https://mock.local/nowhere") end)
check("http/no_route_raises", ok and string.find(err, "no route", 1, true) ~= nil, err)
eq("http/no_route_recorded", #env.errors, before + 1)
eq("http/no_route_stage", env.errors[#env.errors].stage, "http")
end
do
local env = M.new()
env:route("https://mock.local/state", function() return "STATE" end)
env:route("https://mock.local/missing", function() return { status = 404, body = "nope" } end)
env:route("https://mock.local/boom", function() error("route exploded") end)
env:route("https://mock.local/bad", function() return 123 end)
eq("hservice/get", env.HttpService:GetAsync("https://mock.local/state"), "STATE")
eq("hservice/post", env.HttpService:PostAsync("https://mock.local/state", "d"), "STATE")
local r = env.HttpService:RequestAsync({ Url = "https://mock.local/state" })
eq("hservice/success", r.Success, true)
eq("hservice/status", r.StatusCode, 200)
eq("hservice/body", r.Body, "STATE")
local r404 = env.HttpService:RequestAsync({ Url = "https://mock.local/missing" })
eq("hservice/404_success_false", r404.Success, false)
eq("hservice/404_status", r404.StatusCode, 404)
env.HttpService:RequestAsync({ Url = "https://mock.local/state", Method = "POST", Body = "x=1" })
eq("hservice/post_method_logged", env.requests[#env.requests].method, "POST")
local ok2, err2 = raises(function() env.game:HttpGet("https://mock.local/boom") end)
check("http/handler_error_raises", ok2 and string.find(err2, "handler failed", 1, true) ~= nil, err2)
local ok3, err3 = raises(function() env.game:HttpGet("https://mock.local/bad") end)
check("http/bad_return_raises", ok3 and string.find(err3, "must return", 1, true) ~= nil, err3)
check("http/nil_url_raises", (raises(function() env.game:HttpGet(nil) end)))
check("route/bad_pattern", (raises(function() env:route("", function() end) end)))
check("route/bad_handler", (raises(function() env:route("x", nil) end)))
check("hservice/bad_options", (raises(function() env.HttpService:RequestAsync(nil) end)))
end
do
local env = M.new()
local created = 0
env.on_instance = function() created = created + 1 end
local label = env.Instance.new("TextLabel")
eq("inst/class", label.ClassName, "TextLabel")
eq("inst/text_default", label.Text, "")
eq("inst/on_instance", created, 1)
check("inst/isa_self", label:IsA("TextLabel"))
check("inst/isa_instance", label:IsA("Instance"))
check("inst/isa_other_false", not label:IsA("Part"))
local seen = {}
local conn = label:GetPropertyChangedSignal("Text"):Connect(function(new_v, old_v)
seen[#seen + 1] = { new_v, old_v }
end)
eq("signal/count", label:GetPropertyChangedSignal("Text"):Count(), 1)
label.Text = "hello"
eq("signal/fired", #seen, 1)
eq("signal/new_value", seen[1][1], "hello")
eq("signal/old_value", seen[1][2], "")
label.Text = "hello"
eq("signal/same_no_fire", #seen, 1)
local second = 0
local conn2 = label:GetPropertyChangedSignal("Text"):Connect(function() second = second + 1 end)
label.Text = "world"
eq("signal/both", second, 1)
eq("signal/first_still", #seen, 2)
eq("signal/disconnect_true", conn.Disconnect(), true)
eq("signal/disconnect_false_twice", conn.Disconnect(), false)
eq("signal/count_after_disconnect", label:GetPropertyChangedSignal("Text"):Count(), 1)
label.Text = "again"
eq("signal/disconnected_not_called", #seen, 2)
eq("signal/other_still_called", second, 2)
conn2.Disconnect()
local keys = {}
local cconn = label.Changed:Connect(function(k) keys[#keys + 1] = k end)
label.Name = "Renamed"
label.Text = "t"
eq("changed/first", keys[1], "Name")
eq("changed/second", keys[2], "Text")
cconn.Disconnect()
local cx_seen, cx_extra = 0, "unset"
local cconn2 = label.Changed:Connect(function(k, extra)
cx_seen = cx_seen + 1
cx_extra = extra
end)
local cx_all = -1
local cconn3 = label.Changed:Connect(function(...)
cx_all = select("#", ...)
end)
label.Name = "Renamed2"
eq("changed/extra_arg_nil", cx_extra, nil)
eq("changed/one_arg_only", cx_all, 1)
eq("changed/cx_seen", cx_seen, 1)
cconn2.Disconnect()
cconn3.Disconnect()
local after_err = 0
label:GetPropertyChangedSignal("Text"):Connect(function() error("listener boom") end)
label:GetPropertyChangedSignal("Text"):Connect(function() after_err = after_err + 1 end)
local before = #env.errors
label.Text = "oops"
eq("signal/error_isolated", after_err, 1)
eq("signal/error_recorded", #env.errors, before + 1)
eq("signal/error_stage", env.errors[#env.errors].stage, "signal")
local sig = new_signal()
sig:Connect(function() end)
sig:Connect(function() error("x") end)
local fired, errs = sig:Fire(1)
eq("signal/direct_fired", fired, 2)
eq("signal/direct_errs", #errs, 1)
check("signal/bad_connect", (raises(function() sig:Connect("no") end)))
local s2 = new_signal()
local c2a = s2:Connect(function() end)
local c2b = s2:Connect(function() end)
eq("signal/dall_count", s2:DisconnectAll(), 2)
eq("signal/dall_count_again", s2:DisconnectAll(), 0)
eq("signal/dall_empty", s2:Count(), 0)
eq("signal/dall_connected_false", c2a.Connected, false)
eq("signal/dall_disconnect_false", c2b.Disconnect(), false)
local c2c = s2:Connect(function() end)
eq("signal/dall_reusable", s2:Count(), 1)
c2c.Disconnect()
check("inst/changed_readonly", (raises(function() label.Changed = 1 end)))
check("inst/internal_key_readonly", (raises(function() label._props = {} end)))
check("inst/non_string_key", (raises(function() label[1] = "x" end)))
check("inst/new_bad_type", (raises(function() env.Instance.new(123) end)))
check("inst/new_empty", (raises(function() env.Instance.new("") end)))
eq("inst/not_destroyed", label:IsDestroyed(), false)
local folder = env.Instance.new("Folder")
label.Parent = folder
local killed = 0
label.Changed:Connect(function() killed = killed + 1 end)
label:GetPropertyChangedSignal("Name"):Connect(function() killed = killed + 1 end)
local text_sig = label:GetPropertyChangedSignal("Text")
local changed_sig = label.Changed
local name_sig = label:GetPropertyChangedSignal("Name")
local keep_conn = label:GetPropertyChangedSignal("Text"):Connect(function() end)
local keep_conn_changed = label.Changed:Connect(function() end)
check("inst/sig_listeners_before", text_sig:Count() > 0 and changed_sig:Count() > 0
and name_sig:Count() > 0)
label:Destroy()
eq("inst/destroyed", label:IsDestroyed(), true)
eq("inst/parent_nil", label.Parent, nil)
eq("inst/text_sig_cleared", text_sig:Count(), 0)
eq("inst/name_sig_cleared", name_sig:Count(), 0)
eq("inst/changed_cleared", changed_sig:Count(), 0)
local left = text_sig:Fire("x", "") + changed_sig:Fire("Text") + name_sig:Fire("y", "x")
eq("inst/cleared_no_fire", left, 0)
eq("inst/cleared_cb_untouched", killed, 0)
eq("inst/conn_after_destroy_false", keep_conn.Connected, false)
eq("inst/conn_disconnect_after_destroy", keep_conn.Disconnect(), false)
eq("inst/changed_conn_after_destroy_false", keep_conn_changed.Connected, false)
check("inst/destroy_twice_ok", not (raises(function() label:Destroy() end)))
local ok_d, err_d = raises(function() label.Text = "nope" end)
check("inst/set_after_destroy", ok_d and string.find(err_d, "destroyed", 1, true) ~= nil, err_d)
local extra = env.Instance.new("TextButton")
eq("inst/button_class", extra.ClassName, "TextButton")
eq("inst/count", #env.instances, 3)
local fake = setmetatable({}, getmetatable(extra))
local ok_f1, err_f1 = raises(function() fake:Destroy() end)
check("fake/destroy_not_initialized", ok_f1 and string.find(err_f1, "not initialized", 1, true) ~= nil, err_f1)
local ok_f2, err_f2 = raises(function() return fake.Text end)
check("fake/read_not_initialized", ok_f2 and string.find(err_f2, "not initialized", 1, true) ~= nil, err_f2)
end
do
local env = M.new()
eq("genv/same_table", env.getgenv(), env.shared)
env.getgenv().answer = 42
eq("genv/shared_read", env.shared.answer, 42)
local a, b = { name = "a" }, { name = "b" }
eq("gc/track_first", env:track(a), true)
eq("gc/track_second", env:track(b), true)
eq("gc/track_dup_false", env:track(a), false)
env.shared.untracked = { name = "loose" }
env.shared.holder = { inner = { name = "deep" } }
local cnt = {}
local list = env.getgc()
for i = 1, #list do
local n = list[i].name
if n ~= nil then
cnt[n] = (cnt[n] or 0) + 1
end
end
eq("gc/scan_tracked_a", cnt.a, 1)
eq("gc/scan_tracked_b", cnt.b, 1)
eq("gc/scan_untracked", cnt.loose, 1)
eq("gc/scan_deep", cnt.deep, 1)
eq("gc/scan_dedup", cnt.a, 1)
local before = #env.getgc()
list[1] = nil
eq("gc/copy_isolated", #env.getgc(), before)
check("gc/track_non_table", (raises(function() env:track("x") end)))
local order = {}
env.task.spawn(function(x, y) order[#order + 1] = x .. y end, "a", "b")
env.task.defer(function() order[#order + 1] = "c" end)
eq("task/queued", env:pending(), 2)
eq("task/not_run_yet", #order, 0)
eq("task/flush_one", env:flush(1), 1)
eq("task/one_text", order[1], "ab")
eq("task/flush_rest", env:flush(), 1)
eq("task/second_text", order[2], "c")
eq("task/empty_after", env:pending(), 0)
local after = 0
env.task.spawn(function() error("task boom") end)
env.task.spawn(function() after = after + 1 end)
eq("task/flush_two", env:flush(), 2)
eq("task/error_isolated", after, 1)
eq("task/error_stage", env.errors[#env.errors].stage, "task")
eq("task/flush_zero", env:flush(0), 0)
check("task/flush_negative", (raises(function() env:flush(-1) end)))
check("task/flush_float", (raises(function() env:flush(1.5) end)))
check("task/spawn_non_function", (raises(function() env.task.spawn(1) end)))
local seq = {}
for i = 1, 100 do
env.task.spawn(function(n) seq[#seq + 1] = n end, i)
end
eq("task/bulk_pending", env:pending(), 100)
eq("task/bulk_flush_30", env:flush(30), 30)
eq("task/bulk_pending_after", env:pending(), 70)
eq("task/bulk_seq_first", seq[1], 1)
eq("task/bulk_seq_30", seq[30], 30)
eq("task/bulk_head", env._head, 30)
eq("task/bulk_flush_rest", env:flush(), 70)
eq("task/bulk_seq_last", seq[100], 100)
eq("task/bulk_empty", env:pending(), 0)
eq("task/bulk_compacted", env._head, 0)
eq("task/bulk_seq_count", #seq, 100)
env.task.spawn(function() end)
env.task.spawn(function() end)
env:flush(1)
eq("task/head_after_partial", env._head, 1)
eq("task/pending_after_partial", env:pending(), 1)
env:reset()
for i = 1, 70 do
env.task.spawn(function() end)
end
eq("task/flush_64", env:flush(64), 64)
eq("task/compacted_at_64", env._head, 0)
eq("task/pending_after_64", env:pending(), 6)
eq("task/flush_over_limit", env:flush(100), 6)
eq("task/empty_after_over", env:pending(), 0)
eq("task/flush_over_limit_empty", env:flush(100), 0)
env:reset()
eq("reset/requests", #env.requests, 0)
eq("reset/errors", #env.errors, 0)
eq("reset/gc", #env.getgc(), 0)
eq("reset/head", env._head, 0)
eq("reset/pending", env:pending(), 0)
end
do
local dict = text_impl.compile({
{ "Free", "空闲" },
{ "Free Mode", "自由模式" },
{ "v1.2", "版本 1.2" },
})
eq("text/long_first", text_impl.replace("Free Mode", dict), "自由模式")
eq("text/short_word", text_impl.replace("Free", dict), "空闲")
eq("text/symbol_exact", text_impl.replace("v1.2", dict), "版本 1.2")
eq("text/non_string", text_impl.replace(nil, dict), nil)
eq("text/too_long", text_impl.replace(string.rep("a", 401), dict), string.rep("a", 401))
check("text/bad_entry", (raises(function() text_impl.compile({ { "", "x" } }) end)))
local obj = {}
local depth = 0
local ok1, out1 = guard_impl.run(obj, "k", function()
depth = depth + 1
local ok2, why = guard_impl.run(obj, "k", function() end)
check("guard/reentry_returns_nil", ok2 == nil and why == "busy")
error("guard boom")
end)
eq("guard/error_returns_false", ok1, false)
check("guard/error_passthrough", tostring(out1):find("guard boom", 1, true) ~= nil)
eq("guard/released_after_error", guard_impl.is_busy(obj, "k"), false)
eq("guard/depth", depth, 1)
local ok3, val = guard_impl.run(obj, "k", function() return 7 end)
eq("guard/success", ok3, true)
eq("guard/value", val, 7)
check("guard/bad_fn", (raises(function() guard_impl.run(obj, "k", 1) end)))
local ok_n1, err_n1 = raises(function() guard_impl.run(nil, "k", function() end) end)
check("guard/run_nil_obj_raises", ok_n1 and string.find(err_n1, "guard object", 1, true) ~= nil, err_n1)
local ok_n2, err_n2 = raises(function() guard_impl.acquire(nil, "k") end)
check("guard/acquire_nil_obj_raises", ok_n2 and string.find(err_n2, "guard object", 1, true) ~= nil, err_n2)
local ok_n3, err_n3 = raises(function() guard_impl.acquire(123, "k") end)
check("guard/acquire_number_obj_raises", ok_n3 and string.find(err_n3, "guard object", 1, true) ~= nil, err_n3)
local ok_n4, err_n4 = raises(function() guard_impl.acquire("x", "k") end)
check("guard/acquire_string_obj_raises", ok_n4 and string.find(err_n4, "guard object", 1, true) ~= nil, err_n4)
check("guard/is_busy_nil_obj_raises", (raises(function() guard_impl.is_busy(nil, "k") end)))
check("guard/run_bad_obj_leaves_clean", not guard_impl.is_busy(obj, "other"))
local sch = sched_impl.new({ period = 8 })
local ticks = {}
sch:add(function(c) ticks[#ticks + 1] = c end)
local _, total = sch:run(24)
eq("sched/fired", total, 3)
eq("sched/last_tick", ticks[3], 24)
sch:reset()
eq("sched/reset", sch.count, 0)
check("sched/bad_period", (raises(function() sched_impl.new({ period = 0 }) end)))
check("sched/bad_add", (raises(function() sch:add("x") end)))
end
do
local d = M.demo()
eq("demo/body", d.body, '{"tier":"free","ok":true}')
eq("demo/label_text", d.label_text, "自由模式")
eq("demo/label_translated", d.label_translated, "自由模式")
eq("demo/hook_calls_once", d.hook_calls, 1)
eq("demo/scans_3", d.scans, 3)
eq("demo/last_scan_hits", d.last_scan_hits, 1)
eq("demo/flag_set", d.flag, true)
eq("demo/pending_zero", d.pending, 0)
eq("demo/no_errors", d.errors, 0)
end
do
local env = M.new()
local g = env.game
local players = g:GetService("Players")
eq("svc/players_singleton", g:GetService("Players"), players)
eq("svc/players_direct", g.Players, players)
local ws = g:GetService("Workspace")
eq("svc/workspace_direct", g.Workspace, ws)
eq("svc/workspace_class", ws.ClassName, "Workspace")
eq("svc/replicated_storage", g:GetService("ReplicatedStorage").ClassName, "ReplicatedStorage")
local rsvc = g:GetService("RunService")
check("svc/runservice_is_client", rsvc:IsClient() == true and rsvc:IsServer() == false)
check("svc/runservice_is_studio", rsvc:IsStudio() == false)
local uis = g:GetService("UserInputService")
eq("svc/uis_focused_nil", uis:GetFocusedTextBox(), nil)
local unk = g:GetService("TweenService")
check("svc/unknown_stub", unk._stub == true and unk.Name == "TweenService")
eq("svc/unknown_singleton", g:GetService("TweenService"), unk)
check("svc/bad_empty", (raises(function() g:GetService("") end)))
check("svc/bad_type", (raises(function() g:GetService(nil) end)))
eq("svc/register", env:register_service("Custom", { Name = "Custom" }), g:GetService("Custom"))
eq("svc/localplayer_name", players.LocalPlayer.Name, "LocalPlayer")
eq("svc/localplayer_userid", players.LocalPlayer.UserId, 1)
eq("svc/players_list_len", #players:GetPlayers(), 1)
eq("svc/players_list_item", players:GetPlayers()[1], players.LocalPlayer)
eq("svc/player_from_character_nil", players:GetPlayerFromCharacter(nil), nil)
eq("svc/internal_not_in_instances", #env.instances, 0)
local began, ended = 0, 0
uis.InputBegan:Connect(function(input)
if input.KeyCode == "E" then
began = began + 1
end
end)
uis.InputEnded:Connect(function(input)
if input.KeyCode == "E" then
ended = ended + 1
end
end)
env:press_key("E", true)
check("uis/key_down", uis:IsKeyDown("E") == true)
env:press_key("E", false)
check("uis/key_up", uis:IsKeyDown("E") == false)
eq("uis/input_began", began, 1)
eq("uis/input_ended", ended, 1)
local beats = {}
rsvc.Heartbeat:Connect(function(dt)
beats[#beats + 1] = dt
end)
env:advance(0.5)
eq("svc/heartbeat_fired", #beats, 1)
eq("svc/heartbeat_dt", beats[1], 0.5)
check("svc/advance_bad_dt", (raises(function() env:advance(-1) end)))
end
do
local env = M.new({ tick_base = 1000 })
eq("time/tick_start", env.tick(), 1000)
eq("time/os_time_start", env.os.time(), 1000)
eq("time/os_clock_start", env.os.clock(), 0)
local got = {}
env.task.delay(2, function(x)
got[#got + 1] = x
end, "later")
env.task.spawn(function()
got[#got + 1] = "queued"
end)
eq("time/delay_not_yet", #got, 0)
eq("time/advance_no_delay", env:advance(1), 0)
eq("time/advance_flushed", got[1], "queued")
eq("time/advance_ran_delay", env:advance(1), 1)
eq("time/delay_arg", got[#got], "later")
eq("time/tick_after", env.tick(), 1002)
eq("time/os_time_after", env.os.time(), 1002)
eq("time/os_clock_after", env.os.clock(), 2)
eq("time/wait_ret", env.task.wait(0.5), 0.5)
eq("time/os_clock_wait", env.os.clock(), 2.5)
eq("time/tick_float", env.tick(), 1002.5)
local flushed = 0
env.globals.task.spawn(function()
flushed = flushed + 1
end)
env.globals.wait(0)
eq("time/wait_flushes", flushed, 1)
eq("time/wait_alias", env.wait, env.task.wait)
eq("time/globals_game", env.globals.game, env.game)
eq("time/globals_workspace", env.globals.workspace, env.game.Workspace)
check("time/wait_negative", (raises(function() env.task.wait(-1) end)))
check("time/wait_bad_type", (raises(function() env.task.wait("x") end)))
check("time/delay_bad_time", (raises(function() env.task.delay("x", function() end) end)))
check("time/delay_bad_fn", (raises(function() env.task.delay(1, 2) end)))
eq("time/default_wait", env.task.wait(), 1 / 60)
end
do
local env = M.new()
local folder = env.Instance.new("Folder")
local model = env.Instance.new("Model")
local label = env.Instance.new("TextLabel")
folder.Name = "Root"
model.Name = "Model"
label.Name = "Label"
label.Parent = model
model.Parent = folder
eq("tree/fullname_leaf", label:GetFullName(), "Root.Model.Label")
eq("tree/fullname_mid", model:GetFullName(), "Root.Model")
eq("tree/children_count", #folder:GetChildren(), 1)
eq("tree/child_item", folder:GetChildren()[1], model)
local desc = model:GetDescendants()
eq("tree/descendants_count", #desc, 1)
eq("tree/descendants_item", desc[1], label)
eq("tree/find_direct", model:FindFirstChild("Label"), label)
eq("tree/find_missing", model:FindFirstChild("Nope"), nil)
eq("tree/find_recursive", folder:FindFirstChild("Label", true), label)
eq("tree/find_not_recursive", folder:FindFirstChild("Label"), nil)
eq("tree/find_by_class", folder:FindFirstChildOfClass("Model"), model)
eq("tree/waitforchild_found", model:WaitForChild("Label"), label)
eq("tree/is_descendant_deep", label:IsDescendantOf(folder), true)
eq("tree/is_descendant_direct", label:IsDescendantOf(model), true)
eq("tree/is_not_descendant", folder:IsDescendantOf(label), false)
local copy = folder:GetChildren()
copy[1] = nil
eq("tree/children_copy_isolated", #folder:GetChildren(), 1)
local added, removed = {}, {}
folder.ChildAdded:Connect(function(c)
added[#added + 1] = c.Name
end)
folder.ChildRemoved:Connect(function(c)
removed[#removed + 1] = c.Name
end)
local extra = env.Instance.new("Part")
extra.Name = "Part1"
extra.Parent = folder
eq("tree/child_added", added[1], "Part1")
eq("tree/children_after_add", #folder:GetChildren(), 2)
extra.Parent = model
eq("tree/child_removed", removed[1], "Part1")
eq("tree/moved_child", model:FindFirstChild("Part1"), extra)
eq("tree/parent_get", extra.Parent, model)
extra.Parent = nil
eq("tree/unparented", extra.Parent, nil)
eq("tree/children_after_unparent", #model:GetChildren(), 1)
check("tree/parent_bad_type", (raises(function() extra.Parent = "x" end)))
check("tree/parent_self", (raises(function() extra.Parent = extra end)))
check("tree/parent_cycle", (raises(function() folder.Parent = label end)))
check("tree/find_bad_name", (raises(function() folder:FindFirstChild("") end)))
check("tree/is_descendant_bad_arg", (raises(function() label:IsDescendantOf(nil) end)))
local ok_w, err_w = raises(function() model:WaitForChild("Ghost") end)
check("tree/waitforchild_error", ok_w and string.find(err_w, "Ghost", 1, true) ~= nil, err_w)
eq("tree/waitforchild_timeout", model:WaitForChild("Ghost", 1), nil)
env.task.spawn(function()
local late = env.Instance.new("Part")
late.Name = "Late"
late.Parent = model
end)
eq("tree/waitforchild_after_flush", model:WaitForChild("Late"), model:FindFirstChild("Late"))
local sub_removed = {}
folder.ChildRemoved:Connect(function(c)
sub_removed[#sub_removed + 1] = c.Name
end)
folder:Destroy()
eq("tree/destroy_folder", folder:IsDestroyed(), true)
eq("tree/destroy_cascade_child", label:IsDestroyed(), true)
eq("tree/destroy_cascade_parent_nil", label.Parent, nil)
eq("tree/destroy_parent_child_removed", sub_removed[1], "Model")
eq("tree/destroy_children_cleared", #model:GetChildren(), 0)
check("tree/parent_to_destroyed", (raises(function() extra.Parent = folder end)))
end
do
local env = M.new()
env:route("https://mock.local/x", function()
return "real"
end)
local calls = {}
local newfn = function(_, url)
calls[#calls + 1] = url
return "hooked"
end
local orig = env.hookfunction(env.game.HttpGet, newfn)
eq("hook/returns_original_type", type(orig), "function")
eq("hook/result", env.game:HttpGet("https://mock.local/x"), "hooked")
eq("hook/calls", #calls, 1)
eq("hook/call_url", calls[1], "https://mock.local/x")
eq("hook/original_not_called", #env.requests, 0)
eq("hook/restore", env.restorefunction(newfn), true)
eq("hook/after_restore", env.game:HttpGet("https://mock.local/x"), "real")
eq("hook/restore_twice", env.restorefunction(newfn), false)
check("hook/bad_target", (raises(function() env.hookfunction(print, newfn) end)))
check("hook/bad_hook", (raises(function() env.hookfunction(env.game.HttpGet, 1) end)))
check("hook/bad_target_type", (raises(function() env.hookfunction(1, newfn) end)))
local f1 = function()
return "f1"
end
local f2 = function()
return "f2"
end
env.hookfunction(env.tick, f1)
local prev = env.hookfunction(env.tick, f2)
eq("hook/chain_prev", prev, f1)
eq("hook/chain_current", env.tick(), "f2")
eq("hook/restore_hook_fn", env.restorefunction(f2), true)
check("hook/chain_restored", type(env.tick()) == "number")
local obj = setmetatable({}, {
__index = function()
return "ok"
end,
})
local old_idx = env.hookmetamethod(obj, "__index", function(_, k)
return "hooked:" .. tostring(k)
end)
eq("hook/mt_old_type", type(old_idx), "function")
eq("hook/mt_effect", obj.foo, "hooked:foo")
env.hookmetamethod(obj, "__index", old_idx)
eq("hook/mt_restored", obj.foo, "ok")
eq("hook/raw_mt", env.getrawmetatable(obj), getmetatable(obj))
check("hook/mt_no_mt", (raises(function() env.hookmetamethod({}, "__index", function() end) end)))
check("hook/mt_bad_name", (raises(function() env.hookmetamethod(obj, 1, function() end) end)))
check("hook/mt_bad_hook", (raises(function() env.hookmetamethod(obj, "__index", 1) end)))
env.setclipboard("hello")
eq("clipboard/value", env.clipboard, "hello")
eq("clipboard/writes", env.clipboard_writes, 1)
env:reset()
eq("clipboard/reset", env.clipboard, nil)
eq("reset/now", env.now, 0)
end
do
local env = M.new()
local done = 0
local function chain(i)
env.task.spawn(function()
done = done + 1
if i < 300 then
chain(i + 1)
end
env.task.wait(0)
end)
end
chain(1)
env:flush(1000)
eq("review/nested_flush_done", done, 300)
eq("review/nested_flush_errors", #env.errors, 0)
eq("review/nested_flush_pending", env:pending(), 0)
eq("review/flushing_flag_cleared", env._flushing, false)
eq("review/nested_wait_not_reentrant", env:flush(), 0)
local env2 = M.new()
local dcount = 0
local function dchain(i)
env2.task.delay(0, function()
dcount = dcount + 1
if i < 50 then
dchain(i + 1)
end
env2.task.wait(0)
end)
end
dchain(1)
env2:advance(0)
eq("review/delay_wait_count", dcount, 50)
eq("review/delay_wait_errors", #env2.errors, 0)
eq("review/in_delays_flag_cleared", env2._in_delays, false)
local e1, e2 = M.new(), M.new()
local i1, i2 = e1.Instance.new("Part"), e2.Instance.new("Part")
i1.Name = "A"
i2.Name = "B"
e1.hookmetamethod(i1, "__index", function()
return "hooked"
end)
eq("review/mt_own_env", i1.Foo, "hooked")
eq("review/mt_other_env_prop", i2.Name, "B")
eq("review/mt_other_env_method", i2:IsA("Part"), true)
eq("review/mt_mthooks_count", #e1._mthooks, 1)
eq("review/mt_other_raw_mt_differs", e1.getrawmetatable(i1) == e2.getrawmetatable(i2), false)
e1:reset()
eq("review/mt_reset_restores", i1.Name, "A")
eq("review/mt_reset_clears_list", #e1._mthooks, 0)
eq("review/mt_after_reset_method", i1:IsA("Part"), true)
local g = M.new({ gc_limit = 2 })
local inst = g.Instance.new("Part")
local one = g.getgc()
check("review/gc_includes_instance", #one == 1 and one[1] == inst)
eq("review/gc_not_truncated", g.gc_truncated, false)
g.shared.a = {}
g.shared.b = {}
local three = g.getgc()
eq("review/gc_limit_capped", #three, 2)
eq("review/gc_truncated_flag", g.gc_truncated, true)
g:reset()
eq("review/gc_truncated_after_reset", g.gc_truncated, false)
eq("review/gc_default_limit", M.new().gc_limit, 50000)
local gp = M.new()
local gp_inst = gp.Instance.new("Part")
gp_inst.Text = "hello"
local gl = gp.getgc()
eq("review/gc_only_instance_table", #gl, 1)
check("review/gc_props_table_absent", gl[1] == gp_inst and rawget(gl[1], "Text") == nil
and rawget(gl[1], "ClassName") == nil and next(gl[1]) == nil)
local t = M.new()
local rs = t.game:GetService("RunService")
local log = {}
rs.RenderStepped:Connect(function(dt)
log[#log + 1] = "render:" .. dt
end)
rs.Stepped:Connect(function(dt)
log[#log + 1] = "stepped:" .. dt
end)
rs.Heartbeat:Connect(function(dt)
log[#log + 1] = "hb:" .. dt
end)
t:advance(0.25)
eq("review/frame_count", #log, 3)
eq("review/frame_render", log[1], "render:0.25")
eq("review/frame_stepped", log[2], "stepped:0.25")
eq("review/frame_heartbeat", log[3], "hb:0.25")
t:advance(0)
eq("review/advance_zero_fires", #log, 6)
eq("review/advance_zero_dt", log[4], "render:0")
local order = {}
for i = 1, 40 do
rs:BindToRenderStep("b" .. i, 50, function()
order[#order + 1] = i
end)
end
t:advance(0)
local stable = #order == 40
for i = 1, 40 do
if order[i] ~= i then
stable = false
end
end
check("review/bind_same_prio_stable", stable)
rs:UnbindFromRenderStep("b1")
eq("review/unbind_keeps_rest", #rs._bound, 39)
local t2 = M.new()
local rs2 = t2.game:GetService("RunService")
local order2 = {}
rs2:BindToRenderStep("hi", 200, function()
order2[#order2 + 1] = "hi"
end)
rs2:BindToRenderStep("lo", 100, function()
order2[#order2 + 1] = "lo"
end)
t2:advance(0)
eq("review/bind_prio_first", order2[1], "lo")
eq("review/bind_prio_second", order2[2], "hi")
local p = M.new()
local p1 = p.Instance.new("Folder")
p1.Name = "P1"
local p2 = p.Instance.new("Folder")
p2.Name = "P2"
local child = p.Instance.new("Part")
child.Name = "C"
local ev = {}
p1.ChildRemoved:Connect(function()
ev[#ev + 1] = "removed"
end)
p2.ChildAdded:Connect(function()
ev[#ev + 1] = "added"
end)
child.Changed:Connect(function(k)
ev[#ev + 1] = "changed:" .. tostring(k)
end)
child:GetPropertyChangedSignal("Parent"):Connect(function(v, o)
ev[#ev + 1] = "sig:" .. tostring(v and v.Name) .. "<-" .. tostring(o and o.Name)
end)
child.Parent = p1
ev = {}
child.Parent = p2
eq("review/parent_ev1", ev[1], "removed")
eq("review/parent_ev2", ev[2], "added")
eq("review/parent_ev3", ev[3], "sig:P2<-P1")
eq("review/parent_ev4", ev[4], "changed:Parent")
eq("review/parent_ev_count", #ev, 4)
ev = {}
child.Parent = p2
eq("review/parent_same_no_events", #ev, 0)
local ch_n, ch_v = 0, nil
child.Changed:Connect(function(...)
ch_n = select("#", ...)
ch_v = ...
end)
local sig_n, sig_new, sig_old = 0, nil, nil
child:GetPropertyChangedSignal("Name"):Connect(function(...)
sig_n = select("#", ...)
sig_new, sig_old = ...
end)
child.Name = "D"
eq("review/changed_argc", ch_n, 1)
eq("review/changed_arg1", ch_v, "Name")
eq("review/propsig_argc", sig_n, 2)
eq("review/propsig_new", sig_new, "D")
eq("review/propsig_old", sig_old, "C")
local d = p.Instance.new("Folder")
local dk = p.Instance.new("Part")
dk.Parent = d
d:Destroy()
eq("review/wait_destroyed_children_empty", #d:GetChildren(), 0)
eq("review/wait_destroyed_timeout_nil", d:WaitForChild("nope", 1), nil)
check("review/wait_destroyed_raises", (raises(function()
d:WaitForChild("nope")
end)))
local ok_fake, err_fake = raises(function()
d.WaitForChild({}, "x", 1)
end)
check("review/wait_noninstance_msg",
ok_fake and string.find(err_fake, "instance is not initialized", 1, true) ~= nil, err_fake)
local r = M.new({ tick_base = 500 })
r:route("https://mock.local/r", function()
return "r"
end)
local ws = r.game:GetService("Workspace")
r.task.wait(3)
r.setclipboard("x")
local hcalls = 0
r.hookfunction(r.game.HttpGet, function()
hcalls = hcalls + 1
return "hooked"
end)
eq("review/reset_pre_hook", r.game:HttpGet("https://mock.local/r"), "hooked")
r:reset()
eq("review/reset_clipboard_writes_kept", r.clipboard_writes, 1)
eq("review/reset_clipboard_cleared", r.clipboard, nil)
eq("review/reset_services_kept", r.game:GetService("Workspace"), ws)
eq("review/reset_tick_base_kept", r.tick(), 500)
eq("review/reset_routes_kept", #r._routes, 1)
eq("review/reset_hook_cleared", r.game:HttpGet("https://mock.local/r"), "r")
eq("review/reset_hook_calls", hcalls, 1)
check("review/reset_hook_orig_kept", r._hook_orig[r.game.HttpGet] ~= nil)
eq("review/reset_now", r.now, 0)
local ok_h1, err_h1 = raises(function()
r.hookfunction(r.game.GetService, function() end)
end)
check("review/hook_not_hookable_getservice",
ok_h1 and string.find(err_h1, "not a hookable mock API function", 1, true) ~= nil, err_h1)
local ok_h2, err_h2 = raises(function()
r.hookfunction(r.task.spawn, function() end)
end)
check("review/hook_not_hookable_taskspawn",
ok_h2 and string.find(err_h2, "not a hookable mock API function", 1, true) ~= nil, err_h2)
local ok_h3, err_h3 = raises(function()
r.hookfunction(r.Instance.new("Part").IsA, function() end)
end)
check("review/hook_not_hookable_instmethod",
ok_h3 and string.find(err_h3, "not a hookable mock API function", 1, true) ~= nil, err_h3)
local ia = M.new()
local ia_part = ia.Instance.new("Part")
check("review/isa_part_basepart", ia_part:IsA("BasePart") == true)
check("review/isa_part_pvinstance", ia_part:IsA("PVInstance") == true)
check("review/isa_part_self", ia_part:IsA("Part") == true)
check("review/isa_part_instance", ia_part:IsA("Instance") == true)
check("review/isa_part_not_model", ia_part:IsA("Model") == false)
local ia_label = ia.Instance.new("TextLabel")
check("review/isa_label_guiobject", ia_label:IsA("GuiObject") == true)
check("review/isa_label_guibase2d", ia_label:IsA("GuiBase2d") == true)
check("review/isa_label_guibase", ia_label:IsA("GuiBase") == true)
check("review/isa_label_not_basepart", ia_label:IsA("BasePart") == false)
local ia_btn = ia.Instance.new("TextButton")
check("review/isa_button_guibutton", ia_btn:IsA("GuiButton") == true)
local ia_folder = ia.Instance.new("Folder")
check("review/isa_folder_instance", ia_folder:IsA("Instance") == true)
check("review/isa_folder_not_model", ia_folder:IsA("Model") == false)
local ia_model = ia.Instance.new("Model")
check("review/isa_model_pvinstance", ia_model:IsA("PVInstance") == true)
check("review/isa_model_not_folder", ia_model:IsA("Folder") == false)
local ia_ws = ia.game:GetService("Workspace")
check("review/isa_workspace_model", ia_ws:IsA("Model") == true)
check("review/isa_workspace_pvinstance", ia_ws:IsA("PVInstance") == true)
local ia_sg = ia.Instance.new("ScreenGui")
check("review/isa_screengui_layer", ia_sg:IsA("LayerCollector") == true)
check("review/isa_screengui_not_guiobject", ia_sg:IsA("GuiObject") == false)
local ia_unknown = ia.Instance.new("ClickDetector")
check("review/isa_unknown_self", ia_unknown:IsA("ClickDetector") == true)
check("review/isa_unknown_instance", ia_unknown:IsA("Instance") == true)
check("review/isa_unknown_not_basepart", ia_unknown:IsA("BasePart") == false)
check("review/isa_unknown_not_pvinstance", ia_unknown:IsA("PVInstance") == false)
local rs0 = r.game:GetService("RunService")
local uis0 = r.game:GetService("UserInputService")
local pl0 = r.game:GetService("Players")
local cb0 = 0
rs0.Heartbeat:Connect(function() cb0 = cb0 + 1 end)
rs0.RenderStepped:Connect(function() cb0 = cb0 + 1 end)
rs0.Stepped:Connect(function() cb0 = cb0 + 1 end)
rs0:BindToRenderStep("rb", 1, function() cb0 = cb0 + 1 end)
pl0.PlayerAdded:Connect(function() cb0 = cb0 + 1 end)
uis0.InputBegan:Connect(function() cb0 = cb0 + 1 end)
r:advance(0.1)
eq("review/reset_svc_before_fires", cb0, 4)
r:reset()
eq("review/reset_svc_bound_cleared", #rs0._bound, 0)
eq("review/reset_svc_heartbeat_cleared", rs0.Heartbeat:Count(), 0)
eq("review/reset_svc_render_cleared", rs0.RenderStepped:Count(), 0)
eq("review/reset_svc_stepped_cleared", rs0.Stepped:Count(), 0)
eq("review/reset_svc_playeradded_cleared", pl0.PlayerAdded:Count(), 0)
eq("review/reset_svc_inputbegan_cleared", uis0.InputBegan:Count(), 0)
eq("review/reset_svc_same_table", r.game:GetService("RunService"), rs0)
cb0 = 0
r:advance(0.1)
eq("review/reset_svc_no_fire_after", cb0, 0)
local dg = M.new()
local dg_inst = dg.Instance.new("Part")
dg_inst:Destroy()
eq("review/destroy_stays_in_instances", #dg.instances, 1)
eq("review/destroy_instances_first", dg.instances[1], dg_inst)
local dg_list = dg.getgc()
local dg_seen = false
for i = 1, #dg_list do
if dg_list[i] == dg_inst then
dg_seen = true
end
end
eq("review/destroy_getgc_still_sees_shell", dg_seen, true)
eq("review/destroy_shell_isdestroyed", dg_inst:IsDestroyed(), true)
local db = M.new()
eq("review/delay_budget_default", db.delay_budget, 10000)
db.delay_budget = 3
local db_count = 0
local function db_renew()
db_count = db_count + 1
db.task.delay(0, db_renew)
end
db.task.delay(0, db_renew)
eq("review/delay_budget_ran", db:advance(0), 3)
eq("review/delay_budget_count", db_count, 3)
eq("review/delay_budget_truncated", db.delays_truncated, true)
check("review/delay_budget_leftover", #db._delays >= 1 and db._delays[1].due <= db.now)
eq("review/delay_budget_second", db:advance(0), 3)
check("review/delay_budget_leftover_still", #db._delays >= 1)
db:reset()
eq("review/delay_budget_reset_flag", db.delays_truncated, false)
local db3 = M.new()
local db3_count = 0
local function db3_renew()
db3_count = db3_count + 1
db3.task.delay(0, db3_renew)
end
db3.task.delay(0, db3_renew)
db3:advance(0)
eq("review/delay_budget_default_caps", db3_count, 10000)
eq("review/delay_budget_default_flag", db3.delays_truncated, true)
check("review/new_gc_limit_zero", (raises(function() M.new({ gc_limit = 0 }) end)))
check("review/new_gc_limit_negative", (raises(function() M.new({ gc_limit = -1 }) end)))
check("review/new_gc_limit_string", (raises(function() M.new({ gc_limit = "x" }) end)))
check("review/new_gc_limit_float", (raises(function() M.new({ gc_limit = 1.5 }) end)))
eq("review/new_gc_limit_ok", M.new({ gc_limit = 5 }).gc_limit, 5)
check("review/new_on_instance_bad", (raises(function() M.new({ on_instance = 1 }) end)))
check("review/new_tick_base_bad", (raises(function() M.new({ tick_base = "x" }) end)))
eq("review/new_tick_base_ok", M.new({ tick_base = 123 }).tick_base, 123)
check("review/new_on_instance_ok", (pcall(function() M.new({ on_instance = function() end }) end)))
local gobj = {}
local ok_k1, err_k1 = raises(function() guard_impl.acquire(gobj, nil) end)
check("review/guard_acquire_nil_key",
ok_k1 and string.find(err_k1, "guard key must not be nil", 1, true) ~= nil, err_k1)
local ok_k2, err_k2 = raises(function() guard_impl.is_busy(gobj, nil) end)
check("review/guard_is_busy_nil_key",
ok_k2 and string.find(err_k2, "guard key must not be nil", 1, true) ~= nil, err_k2)
local ok_k3, err_k3 = raises(function() guard_impl.run(gobj, nil, function() end) end)
check("review/guard_run_nil_key",
ok_k3 and string.find(err_k3, "guard key must not be nil", 1, true) ~= nil, err_k3)
local db4 = M.new()
db4.delay_budget = 1
local db4n = 0
for i = 1, 3 do
db4.task.delay(0, function() db4n = db4n + 1 end)
end
eq("selfcheck/trunc_first_ran", db4:advance(0), 1)
eq("selfcheck/trunc_first_flag", db4.delays_truncated, true)
db4.delay_budget = 10
eq("selfcheck/trunc_drain_ran", db4:advance(0), 2)
eq("selfcheck/trunc_flag_cleared", db4.delays_truncated, false)
eq("selfcheck/trunc_drain_done", db4n, 3)
local dbv = M.new()
dbv.task.delay(0, function() end)
dbv.delay_budget = "x"
local ok_b1, err_b1 = raises(function() dbv:advance(0) end)
check("selfcheck/delay_budget_string",
ok_b1 and string.find(err_b1, "delay_budget must be a non-negative integer", 1, true) ~= nil, err_b1)
dbv.delay_budget = 1.5
check("selfcheck/delay_budget_float", (raises(function() dbv:advance(0) end)))
dbv.delay_budget = -1
check("selfcheck/delay_budget_negative", (raises(function() dbv:advance(0) end)))
dbv.delay_budget = 0
eq("selfcheck/delay_budget_zero_ran", dbv:advance(0), 0)
eq("selfcheck/delay_budget_zero_kept", dbv.delays_truncated, true)
eq("selfcheck/delay_budget_zero_queue", #dbv._delays, 1)
local r2 = M.new()
local r2fired = {}
r2.task.delay(0, function()
r2fired[#r2fired + 1] = "a"
r2:reset()
end)
r2.task.delay(0, function() r2fired[#r2fired + 1] = "b" end)
r2.task.delay(0, function() r2fired[#r2fired + 1] = "c" end)
eq("selfcheck/reset_in_delay_ran", r2:advance(0), 1)
eq("selfcheck/reset_in_delay_only_first", #r2fired, 1)
eq("selfcheck/reset_in_delay_first", r2fired[1], "a")
eq("selfcheck/reset_in_delay_queue_empty", #r2._delays, 0)
eq("selfcheck/reset_in_delay_flag", r2.delays_truncated, false)
eq("selfcheck/reset_in_delay_indelays", r2._in_delays, false)
local w2 = M.new()
local wsvc = w2.game:GetService("Workspace")
local wfired = 0
wsvc.ChildAdded:Connect(function() wfired = wfired + 1 end)
wsvc.Changed:Connect(function() wfired = wfired + 1 end)
local wp = w2.Instance.new("Part")
wp.Parent = wsvc
eq("selfcheck/reset_ws_before", wfired, 1)
w2:reset()
local wp2 = w2.Instance.new("Part")
wp2.Parent = wsvc
eq("selfcheck/reset_ws_no_fire_after", wfired, 1)
eq("selfcheck/reset_ws_childadded_cleared", wsvc.ChildAdded:Count(), 0)
eq("selfcheck/reset_ws_changed_cleared", wsvc.Changed:Count(), 0)
eq("selfcheck/reset_ws_same_table", w2.game:GetService("Workspace"), wsvc)
local ok_l1, err_l1 = raises(function() guard_impl.release(nil, "k") end)
check("selfcheck/guard_release_bad_obj",
ok_l1 and string.find(err_l1, "guard object must be a table or userdata", 1, true) ~= nil, err_l1)
local ok_l2, err_l2 = raises(function() guard_impl.release({}, nil) end)
check("selfcheck/guard_release_nil_key",
ok_l2 and string.find(err_l2, "guard key must not be nil", 1, true) ~= nil, err_l2)
local gok = {}
guard_impl.acquire(gok, "k")
guard_impl.release(gok, "k")
eq("selfcheck/guard_release_ok", guard_impl.is_busy(gok, "k"), false)
local ia3 = M.new()
local ia3_tool = ia3.Instance.new("Tool")
eq("selfcheck3/isa_tool_backpack", ia3_tool:IsA("BackpackItem"), true)
eq("selfcheck3/isa_tool_instance", ia3_tool:IsA("Instance"), true)
eq("selfcheck3/isa_tool_part", ia3_tool:IsA("BasePart"), false)
eq("selfcheck3/isa_backpack_backpack", ia3.Instance.new("BackpackItem"):IsA("BackpackItem"), true)
local ia3_bg = ia3.Instance.new("BillboardGui")
eq("selfcheck3/isa_billboard_layer", ia3_bg:IsA("LayerCollector"), true)
eq("selfcheck3/isa_billboard_base2d", ia3_bg:IsA("GuiBase2d"), true)
eq("selfcheck3/isa_billboard_guibase", ia3_bg:IsA("GuiBase"), true)
eq("selfcheck3/isa_billboard_not_guiobject", ia3_bg:IsA("GuiObject"), false)
local ia3_sg = ia3.Instance.new("SurfaceGui")
eq("selfcheck3/isa_surface_layer", ia3_sg:IsA("LayerCollector"), true)
eq("selfcheck3/isa_surface_guibase", ia3_sg:IsA("GuiBase"), true)
eq("selfcheck3/isa_surface_not_instance_only", ia3_sg:IsA("Instance"), true)
local f3 = M.new()
local f3seq = {}
f3.task.spawn(function()
f3seq[#f3seq + 1] = "x"
f3.task.spawn(function() f3seq[#f3seq + 1] = "y" end)
end)
eq("selfcheck3/flush_default_drains", f3:flush(), 2)
eq("selfcheck3/flush_default_pending", f3:pending(), 0)
eq("selfcheck3/flush_default_seq", table.concat(f3seq, ","), "x,y")
local ok_nan_f, err_nan_f = raises(function() f3:flush(0 / 0) end)
check("selfcheck3/flush_nan",
ok_nan_f and string.find(err_nan_f, "flush limit must be a non-negative integer", 1, true) ~= nil, err_nan_f)
local f4 = M.new()
local f4seq = {}
f4.task.spawn(function()
f4seq[#f4seq + 1] = "a"
f4:reset()
f4seq[#f4seq + 1] = "fl:" .. tostring(f4._flushing)
f4.task.spawn(function() f4seq[#f4seq + 1] = "inner" end)
f4.task.wait(0)
f4seq[#f4seq + 1] = "after"
end)
f4.task.spawn(function() f4seq[#f4seq + 1] = "b" end)
eq("selfcheck3/flush_reset_ran", f4:flush(), 1)
eq("selfcheck3/flush_reset_seq", table.concat(f4seq, ","), "a,fl:true,after")
eq("selfcheck3/flush_reset_pending", f4:pending(), 1)
eq("selfcheck3/flush_reset_flag", f4._flushing, false)
eq("selfcheck3/flush_reset_next_ran", f4:flush(), 1)
eq("selfcheck3/flush_reset_next_seq", f4seq[#f4seq], "inner")
local f5 = M.new()
local f5flag
f5.task.delay(0, function()
f5:reset()
f5flag = f5._in_delays
end)
f5:advance(0)
eq("selfcheck3/reset_keeps_in_delays", f5flag, true)
eq("selfcheck3/reset_in_delays_cleared", f5._in_delays, false)
local a3 = M.new()
local a3_hb = 0
local a3_rs = a3.game:GetService("RunService")
a3_rs.Heartbeat:Connect(function()
a3_hb = a3_hb + 1
a3:advance(0)
end)
a3:advance(0)
eq("selfcheck3/advance_nested_hb_once", a3_hb, 1)
eq("selfcheck3/advance_nested_err_count", #a3.errors, 1)
eq("selfcheck3/advance_nested_err_stage", a3.errors[1].stage, "signal")
check("selfcheck3/advance_nested_err_msg",
string.find(tostring(a3.errors[1].err), "advance cannot be called during advance", 1, true) ~= nil,
a3.errors[1].err)
eq("selfcheck3/advance_flag_cleared", a3._advancing, false)
eq("selfcheck3/advance_usable_after", a3:advance(0), 0)
local a4 = M.new()
a4.task.delay(0, function() end)
a4.delay_budget = "x"
local ok_a4 = raises(function() a4:advance(0) end)
check("selfcheck3/advance_budget_raises", ok_a4)
eq("selfcheck3/advance_budget_flag_cleared", a4._advancing, false)
a4.delay_budget = 10
eq("selfcheck3/advance_after_budget_fix", a4:advance(0), 1)
local n3 = M.new()
check("selfcheck3/advance_nan", (raises(function() n3:advance(0 / 0) end)))
check("selfcheck3/wait_nan", (raises(function() n3.task.wait(0 / 0) end)))
check("selfcheck3/delay_nan", (raises(function() n3.task.delay(0 / 0, function() end) end)))
check("selfcheck3/waitforchild_timeout_nan",
(raises(function() n3.Instance.new("Folder"):WaitForChild("x", 0 / 0) end)))
end
print(string.format("MOCK ENV TEST: pass=%d fail=%d", pass, fail))
return { pass = pass, fail = fail }
end
if not SILENT then
do
local ok, r = pcall(M.run_tests)
if ok and type(r) == "table" then
print(string.format("[mockenv] 自测完成 pass=%d fail=%d", r.pass, r.fail))
if r.fail > 0 then
print("[mockenv] 有断言失败，把上面的 FAIL 行发我")
else
print("[mockenv] 全部通过；自己测逻辑: local env = M.new()")
end
else
print("[mockenv] run_tests 出错: " .. tostring(r))
end
end
end
return M
