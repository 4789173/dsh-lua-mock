local SILENT = false
local unpack_ = table.unpack or unpack
local pack = function(...)
return { n = select("#", ...), ... }
end
local host_os = os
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
local HOST_MTS = {}
do
local probes = { "", 0, true, print, coroutine.create(function() end) }
for i = 1, #probes do
local mt = getmetatable(probes[i])
if mt ~= nil then
HOST_MTS[mt] = true
end
end
end
local ENV_MT_OWNER = setmetatable({}, { __mode = "k" })
local ENUM_MT_KIND = setmetatable({}, { __mode = "k" })
local function same_value(a, b)
if a == b then
return true
end
return a ~= a and b ~= b
end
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
local function fire_ancestry_changed(inst, new_parent)
local st = STATE[inst]
if st == nil then
return
end
local _, errs = st.ancestry_changed:Fire(inst, new_parent)
report_signal_errs(st.env, errs)
local kids = {}
for i = 1, #st.children do
kids[i] = st.children[i]
end
for i = 1, #kids do
fire_ancestry_changed(kids[i], new_parent)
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
if k == "AttributeChanged" then
return st.attr_changed
end
if k == "AncestryChanged" then
return st.ancestry_changed
end
if k == "Destroying" then
return st.destroying
end
local im = st.methods
if im ~= nil then
local mm = im[k]
if mm ~= nil then
return mm
end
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
if k == "Changed" or k == "ChildAdded" or k == "ChildRemoved" or k == "AttributeChanged"
or k == "AncestryChanged" or k == "Destroying" then
error(k .. " is read-only", 2)
end
if k == "ClassName" then
error("ClassName is read-only", 2)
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
if k == "Name" and type(v) ~= "string" then
error("Name must be a string, got " .. type(v), 2)
end
if k ~= "Parent" and v == nil then
error("cannot assign nil to property " .. k, 2)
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
if vst_probe.env ~= st.env then
error("cannot parent an instance from another mock environment", 2)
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
fire_ancestry_changed(self, v)
return
end
local old = st.props[k]
if same_value(old, v) then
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
local function check_attr_name(name, fname)
if type(name) ~= "string" or name == "" then
error(fname .. " expects a non-empty attribute name", 3)
end
end
function inst_methods:SetAttribute(name, value)
check_attr_name(name, "SetAttribute")
local st = STATE[self]
if st == nil then
error("instance is not initialized", 2)
end
if st.destroyed then
error("attempted to set attribute on a destroyed instance: " .. name, 2)
end
if value ~= nil and type(value) ~= "string" and type(value) ~= "number" and type(value) ~= "boolean" then
error("attribute value must be a string, number, boolean, or nil, got " .. type(value), 2)
end
local old = st.attrs[name]
if same_value(old, value) then
return nil
end
st.attrs[name] = value
local sig = st.attr_signals[name]
if sig ~= nil then
local _, errs = sig:Fire()
report_signal_errs(st.env, errs)
end
local _, errs = st.attr_changed:Fire(name, value)
report_signal_errs(st.env, errs)
return nil
end
function inst_methods:GetAttribute(name)
check_attr_name(name, "GetAttribute")
local st = STATE[self]
if st == nil then
error("instance is not initialized", 2)
end
return st.attrs[name]
end
function inst_methods:GetAttributes()
local st = STATE[self]
if st == nil then
error("instance is not initialized", 2)
end
local out = {}
for k, v in pairs(st.attrs) do
out[k] = v
end
return out
end
function inst_methods:GetAttributeChangedSignal(name)
check_attr_name(name, "GetAttributeChangedSignal")
local st = STATE[self]
if st == nil then
error("instance is not initialized", 2)
end
local sig = st.attr_signals[name]
if sig == nil then
sig = new_signal()
st.attr_signals[name] = sig
end
return sig
end
local function copy_prop_value(v, seen)
if type(v) ~= "table" then
return v
end
if type(v.Fire) == "function" and type(v.Connect) == "function"
and type(v.DisconnectAll) == "function" then
return nil
end
if seen[v] ~= nil then
return seen[v]
end
local out = {}
seen[v] = out
for k, val in pairs(v) do
out[k] = copy_prop_value(val, seen)
end
return out
end
function inst_methods:Clone()
local st = STATE[self]
if st == nil then
error("instance is not initialized", 2)
end
if st.destroyed then
error("cannot clone a destroyed instance", 2)
end
local env = st.env
local copy = env.Instance.new(st.props.ClassName)
local cst = STATE[copy]
if cst == nil then
error("Clone: Instance.new returned a non-instance", 2)
end
local seen_props = {}
for k, v in pairs(st.props) do
if k ~= "ClassName" and k ~= "Parent" then
local copied = copy_prop_value(v, seen_props)
if copied ~= nil then
cst.props[k] = copied
end
end
end
for k, v in pairs(st.attrs) do
cst.attrs[k] = v
end
for k in pairs(st.tags) do
cst.tags[k] = true
end
for i = 1, #st.children do
local child_copy = inst_methods.Clone(st.children[i])
local ccst = STATE[child_copy]
ccst.props.Parent = copy
cst.children[#cst.children + 1] = child_copy
end
return copy
end
local CLASS_ANCESTORS = {
PVInstance = { "Instance" },
Camera = { "PVInstance", "Instance" },
BasePart = { "PVInstance", "Instance" },
Part = { "BasePart", "PVInstance", "Instance" },
MeshPart = { "BasePart", "PVInstance", "Instance" },
WedgePart = { "BasePart", "PVInstance", "Instance" },
CornerWedgePart = { "BasePart", "PVInstance", "Instance" },
TrussPart = { "BasePart", "PVInstance", "Instance" },
UnionOperation = { "BasePart", "PVInstance", "Instance" },
SpawnLocation = { "BasePart", "PVInstance", "Instance" },
Seat = { "BasePart", "PVInstance", "Instance" },
VehicleSeat = { "BasePart", "PVInstance", "Instance" },
Folder = { "Instance" },
Model = { "PVInstance", "Instance" },
Workspace = { "Model", "PVInstance", "Instance" },
Player = { "Instance" },
LuaSourceContainer = { "Instance" },
RemoteEvent = { "Instance" },
RemoteFunction = { "Instance" },
Script = { "LuaSourceContainer", "Instance" },
LocalScript = { "LuaSourceContainer", "Instance" },
ModuleScript = { "LuaSourceContainer", "Instance" },
GuiBase = { "Instance" },
GuiBase2d = { "GuiBase", "Instance" },
GuiObject = { "GuiBase2d", "GuiBase", "Instance" },
GuiButton = { "GuiObject", "GuiBase2d", "GuiBase", "Instance" },
LayerCollector = { "GuiBase2d", "GuiBase", "Instance" },
ScreenGui = { "LayerCollector", "GuiBase2d", "GuiBase", "Instance" },
BillboardGui = { "LayerCollector", "GuiBase2d", "GuiBase", "Instance" },
SurfaceGui = { "LayerCollector", "GuiBase2d", "GuiBase", "Instance" },
TextLabel = { "GuiObject", "GuiBase2d", "GuiBase", "Instance" },
TextButton = { "GuiButton", "GuiObject", "GuiBase2d", "GuiBase", "Instance" },
ImageButton = { "GuiButton", "GuiObject", "GuiBase2d", "GuiBase", "Instance" },
TextBox = { "GuiObject", "GuiBase2d", "GuiBase", "Instance" },
ImageLabel = { "GuiObject", "GuiBase2d", "GuiBase", "Instance" },
Frame = { "GuiObject", "GuiBase2d", "GuiBase", "Instance" },
ScrollingFrame = { "GuiObject", "GuiBase2d", "GuiBase", "Instance" },
Clothing = { "Instance" },
Shirt = { "Clothing", "Instance" },
Pants = { "Clothing", "Instance" },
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
if st.destroyed or st.destroying_now then
return nil
end
st.destroying_now = true
local _, derrs = st.destroying:Fire()
report_signal_errs(st.env, derrs)
st.destroying_now = false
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
fire_ancestry_changed(self, nil)
for _, sig in pairs(st.signals) do
sig:DisconnectAll()
end
for _, sig in pairs(st.attr_signals) do
sig:DisconnectAll()
end
st.changed:DisconnectAll()
st.child_added:DisconnectAll()
st.child_removed:DisconnectAll()
st.attr_changed:DisconnectAll()
st.ancestry_changed:DisconnectAll()
st.destroying:DisconnectAll()
if st.props.OnClientEvent ~= nil then
st.props.OnClientEvent:DisconnectAll()
end
if st.props.OnServerEvent ~= nil then
st.props.OnServerEvent:DisconnectAll()
end
return nil
end
function inst_methods:IsDestroyed()
return STATE[self].destroyed == true
end
function inst_methods:ClearAllChildren()
local st = STATE[self]
if st == nil then
error("instance is not initialized", 2)
end
local snapshot = {}
for i = 1, #st.children do
snapshot[i] = st.children[i]
end
for i = 1, #snapshot do
local cst = STATE[snapshot[i]]
if cst ~= nil and not cst.destroyed then
inst_methods.Destroy(snapshot[i])
end
end
return nil
end
local function check_tag_name(tag, fname)
if type(tag) ~= "string" or tag == "" then
error(fname .. " expects a non-empty tag name", 3)
end
end
function inst_methods:AddTag(tag)
check_tag_name(tag, "AddTag")
local st = STATE[self]
if st == nil then
error("instance is not initialized", 2)
end
if st.destroyed then
error("attempted to add tag on a destroyed instance: " .. tag, 2)
end
st.tags[tag] = true
return nil
end
function inst_methods:RemoveTag(tag)
check_tag_name(tag, "RemoveTag")
local st = STATE[self]
if st == nil then
error("instance is not initialized", 2)
end
if st.destroyed then
error("attempted to remove tag on a destroyed instance: " .. tag, 2)
end
st.tags[tag] = nil
return nil
end
function inst_methods:HasTag(tag)
check_tag_name(tag, "HasTag")
local st = STATE[self]
if st == nil then
error("instance is not initialized", 2)
end
return st.tags[tag] == true
end
function inst_methods:GetTags()
local st = STATE[self]
if st == nil then
error("instance is not initialized", 2)
end
local out = {}
for k in pairs(st.tags) do
out[#out + 1] = k
end
table.sort(out)
return out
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
if recursive ~= nil and type(recursive) ~= "boolean" then
error("FindFirstChild recursive must be a boolean", 2)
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
function inst_methods:FindFirstChildWhichIsA(class_name, recursive)
if type(class_name) ~= "string" or class_name == "" then
error("FindFirstChildWhichIsA expects a non-empty string", 2)
end
if recursive ~= nil and type(recursive) ~= "boolean" then
error("FindFirstChildWhichIsA recursive must be a boolean", 2)
end
local kids = STATE[self].children
for i = 1, #kids do
if inst_methods.IsA(kids[i], class_name) then
return kids[i]
end
end
if recursive then
for i = 1, #kids do
local r = inst_methods.FindFirstChildWhichIsA(kids[i], class_name, true)
if r ~= nil then
return r
end
end
end
return nil
end
function inst_methods:WaitForChild(name, timeout)
if type(name) ~= "string" or name == "" then
error("WaitForChild expects a non-empty string", 2)
end
if timeout ~= nil and (type(timeout) ~= "number" or timeout ~= timeout or timeout < 0
or timeout == math.huge) then
error("WaitForChild timeout must be a finite non-negative number", 2)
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
function inst_methods:IsAncestorOf(descendant)
if type(descendant) ~= "table" or STATE[descendant] == nil then
error("IsAncestorOf expects an Instance", 2)
end
local cur = STATE[descendant].props.Parent
while cur ~= nil do
if cur == self then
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
if opts.tick_base ~= nil and (type(opts.tick_base) ~= "number" or opts.tick_base ~= opts.tick_base
or opts.tick_base == math.huge or opts.tick_base == -math.huge) then
error("opts.tick_base must be a finite number", 2)
end
local env = {}
env.requests = {}   -- { {method, url, request_body, status, body, error}, ... }
env.errors = {}     -- { {stage, url?, err}, ... }
env.instances = {}
env._routes = {}
env._queue = {}
env._head = 0       -- 队列读指针（已消费的条数）
env._threads = {}   -- task.spawn / task.delay 返回的 thread 句柄 -> 队列/延迟条目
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
env.flush_budget = 10000 -- 不带 limit 的 flush 最多跑多少个任务（防自续期 spawn 把 flush 卡死）
env.flush_truncated = false -- 最近一次 flush 是否撞 flush_budget 停手（显式 limit 的 flush 一律置 false）
env.gc_truncated = false -- 上一次 getgc 是否撞到上限
env.gc_limit = opts.gc_limit or 50000 -- getgc 最多收多少个表（默认 50000，可调小来测截断）
local shared = {}
env.shared = shared
local enum_item_mt, enum_type_mt
local normalize_key -- 定义在 press_key 上方，UserInputService 里先引用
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
if type(status) ~= "number" or status ~= status or status == math.huge
or status == -math.huge or status % 1 ~= 0
or status < 100 or status > 599 then
error("mock_env: handler result.status must be an integer 100-599", 2)
end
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
ENV_MT_OWNER[env_inst_mt] = env
local function make_instance(class_name, internal)
local inst = setmetatable({}, env_inst_mt)
local st = {
props = { ClassName = class_name, Name = class_name, Text = "", Parent = nil },
signals = {},
changed = new_signal(),
child_added = new_signal(),
child_removed = new_signal(),
ancestry_changed = new_signal(),
destroying = new_signal(),
attrs = {},
attr_changed = new_signal(),
attr_signals = {},
children = {},
tags = {},
methods = nil,
destroyed = false,
env = env,
internal = internal == true,
}
STATE[inst] = st
if class_name == "RemoteEvent" or class_name == "RemoteFunction" then
local remote = class_name
local m = {}
local function own(self)
local s = STATE[self]
if s == nil then
error("instance is not initialized", 2)
end
if s.destroyed then
error("attempted to use a destroyed " .. remote, 2)
end
return s
end
if remote == "RemoteEvent" then
st.props.OnClientEvent = new_signal()
st.props.OnServerEvent = new_signal()
m.FireServer = function(self, ...)
local s = own(self)
local lp = env:get_service("Players").LocalPlayer
local _, errs = s.props.OnServerEvent:Fire(lp, ...)
report_signal_errs(env, errs)
return nil
end
m.FireClient = function(self, player, ...)
local s = own(self)
local _, errs = s.props.OnClientEvent:Fire(...)
report_signal_errs(env, errs)
return nil
end
m.FireAllClients = function(self, ...)
local s = own(self)
local _, errs = s.props.OnClientEvent:Fire(...)
report_signal_errs(env, errs)
return nil
end
else
m.InvokeServer = function(self, ...)
local s = own(self)
local cb = s.props.OnServerInvoke
if type(cb) ~= "function" then
return nil
end
return cb(env:get_service("Players").LocalPlayer, ...)
end
m.InvokeClient = function(self, player, ...)
local s = own(self)
local cb = s.props.OnClientInvoke
if type(cb) ~= "function" then
return nil
end
return cb(...)
end
end
st.methods = m
end
if not internal then
env.instances[#env.instances + 1] = inst
end
return inst
end
env.Instance.new = hookable(function(class_name, parent)
if type(class_name) ~= "string" or class_name == "" then
error("Instance.new expects a non-empty class name", 2)
end
if parent ~= nil and (type(parent) ~= "table" or STATE[parent] == nil) then
error("Instance.new expects an Instance or nil as second argument", 2)
end
if parent ~= nil then
local pst = STATE[parent]
if pst.env ~= env then
error("Instance.new: cannot parent an instance from another mock environment", 2)
end
if pst.destroyed then
error("Instance.new: cannot parent to a destroyed instance", 2)
end
end
local inst = make_instance(class_name, false)
if env.on_instance ~= nil then
env.on_instance(inst)
end
if parent ~= nil then
inst.Parent = parent
end
return inst
end)
local function spawn(fn, ...)
if type(fn) ~= "function" then
error("task.spawn expects a function", 2)
end
local co = coroutine.create(fn)
local item = { fn = fn, args = pack(...), thread = co, cancelled = false, ran = false }
env._queue[#env._queue + 1] = item
env._threads[co] = item
return co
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
local cap
if unlimited then
cap = self.flush_budget
if type(cap) ~= "number" or cap ~= cap or cap < 0 or cap % 1 ~= 0 then
error("flush_budget must be a non-negative integer", 2)
end
else
cap = limit
end
self._flushing = true
local q = self._queue
local ran = 0
while ran < cap and self._queue == q and self._head < #q do
self._head = self._head + 1
local item = q[self._head]
ran = ran + 1
if not item.cancelled then
item.ran = true
local ok, err = pcall(item.fn, unpack_(item.args, 1, item.args.n))
if not ok then
self.errors[#self.errors + 1] = { stage = "task", err = err }
end
end
end
self.flush_truncated = unlimited and self._queue == q and self._head < #q and ran >= cap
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
local cam = make_instance("Camera", true)
cam.Name = "CurrentCamera"
cam.CFrame = { Position = { X = 0, Y = 0, Z = 0 }, lookAt = { X = 0, Y = 0, Z = 0 } }
cam.Position = { X = 0, Y = 0, Z = 0 }
cam.LookAt = function(self, target)
local st = STATE[self]
if st == nil then
error("Camera.LookAt: instance is not initialized", 2)
end
if type(target) ~= "table" then
error("Camera.LookAt expects a Vector3-like table", 2)
end
st.props.CFrame = { Position = st.props.Position, lookAt = target }
return nil
end
ws.CurrentCamera = cam
env.camera = cam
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
if type(prio) ~= "number" or prio ~= prio or prio == math.huge or prio == -math.huge then
error("BindToRenderStep expects a finite number priority", 2)
end
local kept = {}
for i = 1, #self._bound do
if self._bound[i].name ~= name then
kept[#kept + 1] = self._bound[i]
end
end
self._bound = kept
self._bind_seq = (self._bind_seq or 0) + 1
self._bound[#self._bound + 1] = {
name = name,
prio = prio,
fn = fn,
seq = self._bind_seq, -- 同 prio 时按绑定顺序排（table.sort 本身不稳定）
}
return nil
end
function svc:UnbindFromRenderStep(name)
if type(name) ~= "string" or name == "" then
error("UnbindFromRenderStep expects a non-empty name", 2)
end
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
return env._keys[normalize_key(key, "IsKeyDown")] == true
end
function svc:GetFocusedTextBox()
return nil
end
return svc
end
service_creators.TweenService = function()
local svc = { _service = "TweenService" }
function svc:Create(inst, info, goal)
if type(inst) ~= "table" or STATE[inst] == nil then
error("TweenService:Create expects an instance", 2)
end
if STATE[inst].destroyed then
error("TweenService:Create: instance has been destroyed", 2)
end
if type(info) ~= "table" then
error("TweenService:Create expects a TweenInfo table", 2)
end
if type(goal) ~= "table" then
error("TweenService:Create expects a goal table", 2)
end
local tw = {
Instance = inst,
TweenInfo = info,
_goal = goal,
_played = false,
_cancelled = false,
Completed = new_signal(),
}
function tw:Play()
if tw._cancelled then
return nil
end
tw._played = true
local st = STATE[tw.Instance]
if st ~= nil and not st.destroyed then
for k, v in pairs(tw._goal) do
pcall(function()
tw.Instance[k] = v
end)
end
end
local _, errs = tw.Completed:Fire("Completed")
report_signal_errs(env, errs)
return nil
end
function tw:Cancel()
tw._cancelled = true
return nil
end
function tw:Pause()
return nil
end
return tw
end
return svc
end
function env:get_service(name)
if type(name) ~= "string" or name == "" then
error("get_service expects a non-empty string", 2)
end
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
if type(service) ~= "table" then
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
normalize_key = function(key, fname)
if type(key) == "string" then
if key == "" then
error(fname .. " expects a non-empty key name", 2)
end
return key
end
if type(key) == "table" and getmetatable(key) == enum_item_mt
and key.EnumType ~= nil and key.EnumType.Name == "KeyCode" then
return key.Name
end
error(fname .. " expects a non-empty key name", 2)
end
function env:press_key(key, down)
key = normalize_key(key, "press_key")
if down ~= nil and type(down) ~= "boolean" then
error("press_key down must be a boolean", 2)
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
local function insert_delay(due, fn, args, thread)
local list = env._delays
local pos = #list + 1
for i = 1, #list do
if list[i].due > due then
pos = i
break
end
end
local item = { due = due, fn = fn, args = args, thread = thread, cancelled = false, ran = false }
table.insert(list, pos, item)
return item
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
if not item.cancelled then
item.ran = true
local ok, err = pcall(item.fn, unpack_(item.args, 1, item.args.n))
if not ok then
env.errors[#env.errors + 1] = { stage = "task", err = err }
end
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
if type(t) ~= "number" or t ~= t or t < 0 or t == math.huge then
error("task.wait expects a finite non-negative number", 2)
end
env.now = env.now + t
run_due_delays()
env:flush()
return t
end
local function task_delay(t, fn, ...)
if type(t) ~= "number" or t ~= t or t < 0 or t == math.huge then
error("task.delay expects a finite non-negative number", 2)
end
if type(fn) ~= "function" then
error("task.delay expects a function", 2)
end
local co = coroutine.create(fn)
local item = insert_delay(env.now + t, fn, pack(...), co)
env._threads[co] = item
return co
end
local function task_cancel(thread)
if type(thread) ~= "thread" then
error("task.cancel expects a thread", 2)
end
local item = env._threads[thread]
if item == nil or item.cancelled or item.ran then
return false
end
item.cancelled = true
return true
end
local function tick_fn()
return env.tick_base + env.now
end
env.task.wait = hookable(task_wait)
env.task.delay = hookable(task_delay)
env.task.cancel = task_cancel
env.wait = env.task.wait
env.tick = hookable(tick_fn)
env.os = {
time = function()
return math.floor(env.tick_base + env.now)
end,
clock = function()
return env.now
end,
date = function(fmt, t)
if fmt ~= nil and type(fmt) ~= "string" then
error("os.date expects a format string", 2)
end
if t ~= nil and (type(t) ~= "number" or t ~= t) then
error("os.date expects a numeric time", 2)
end
if t ~= nil and (t == math.huge or t == -math.huge) then
error("os.date expects a finite numeric time", 2)
end
local stamp = t ~= nil and math.floor(t) or math.floor(env.tick_base + env.now)
return host_os.date(fmt or "%c", stamp)
end,
}
function env:advance(dt)
if type(dt) ~= "number" or dt ~= dt or dt < 0 or dt == math.huge then
error("advance expects a finite non-negative number", 2)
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
local restored = false
for proxy in pairs(env._hook_orig) do
if env._hooks[proxy] == fn then
env._hooks[proxy] = nil
restored = true
end
end
return restored
end
function env.getrawmetatable(obj)
if obj == nil then
error("getrawmetatable expects an object", 2)
end
local mt = getmetatable(obj)
if mt ~= nil and HOST_MTS[mt] then
error("getrawmetatable: cannot expose a host shared metatable", 2)
end
return mt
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
if type(obj) ~= "table" then
error("hookmetamethod expects a table object", 2)
end
local mt = getmetatable(obj)
if type(mt) ~= "table" then
error("hookmetamethod: object has no metatable", 2)
end
if HOST_MTS[mt] then
error("hookmetamethod: cannot hook a host shared metatable", 2)
end
local owner = ENV_MT_OWNER[mt]
if owner ~= nil and owner ~= env then
error("hookmetamethod: cannot hook another mock environment's instance metatable", 2)
end
local old = mt[name]
mt[name] = hook
env._mthooks[#env._mthooks + 1] = { mt = mt, name = name, old = old }
return old
end
env.setclipboard = hookable(function(text)
if type(text) ~= "string" then
error("setclipboard expects a string", 2)
end
env.clipboard = text
env.clipboard_writes = env.clipboard_writes + 1
return nil
end)
local function typeof_fn(v)
if type(v) == "table" then
if STATE[v] ~= nil then
return "Instance"
end
local mt = getmetatable(v)
if mt ~= nil then
local kind = ENUM_MT_KIND[mt]
if kind ~= nil then
return kind
end
end
end
return type(v)
end
env.warnings = {}
local function warn_fn(...)
local n = select("#", ...)
local parts = {}
for i = 1, n do
parts[i] = tostring((select(i, ...)))
end
env.warnings[#env.warnings + 1] = parts
return nil
end
local function shallow_copy(t)
local out = {}
for k, v in pairs(t) do
out[k] = v
end
return out
end
local g_string = shallow_copy(string)
function g_string.split(s, sep, maxParts)
if type(s) ~= "string" then
error("string.split expects a string", 2)
end
if sep == nil then
sep = ","
end
if type(sep) ~= "string" then
error("string.split separator must be a string", 2)
end
if maxParts ~= nil and maxParts ~= math.huge and (type(maxParts) ~= "number"
or maxParts ~= maxParts or maxParts < 0 or maxParts % 1 ~= 0) then
error("string.split maxParts must be a non-negative integer", 2)
end
local out = {}
if sep == "" then
for i = 1, #s do
out[i] = string.sub(s, i, i)
end
return out
end
local pos, cuts = 1, 0
while maxParts == nil or cuts < maxParts do
local a, b = string.find(s, sep, pos, true)
if a == nil then
break
end
out[#out + 1] = string.sub(s, pos, a - 1)
pos = b + 1
cuts = cuts + 1
end
out[#out + 1] = string.sub(s, pos)
return out
end
local g_table = shallow_copy(table)
function g_table.find(t, value, init)
if type(t) ~= "table" then
error("table.find expects a table", 2)
end
local i = init
if i == nil then
i = 1
elseif type(i) ~= "number" or i ~= i then
error("table.find init must be a number", 2)
end
if i < 1 then
i = 1
end
for k = i, #t do
if t[k] == value then
return k
end
end
return nil
end
function g_table.create(n, value)
if type(n) ~= "number" or n ~= n or n < 0 or n % 1 ~= 0 then
error("table.create expects a non-negative integer", 2)
end
local out = {}
for i = 1, n do
out[i] = value
end
return out
end
function g_table.clear(t)
if type(t) ~= "table" then
error("table.clear expects a table", 2)
end
for k in pairs(t) do
t[k] = nil
end
return nil
end
local g_math = shallow_copy(math)
function g_math.clamp(x, lo, hi)
if type(x) ~= "number" or type(lo) ~= "number" or type(hi) ~= "number" then
error("math.clamp expects numbers", 2)
end
if lo > hi then
error("math.clamp: max must be greater than or equal to min", 2)
end
if x < lo then
return lo
end
if x > hi then
return hi
end
return x
end
function g_math.round(x)
if type(x) ~= "number" then
error("math.round expects a number", 2)
end
if x >= 0 then
return math.floor(x + 0.5)
end
return math.ceil(x - 0.5)
end
function g_math.sign(x)
if type(x) ~= "number" then
error("math.sign expects a number", 2)
end
if x > 0 then
return 1
end
if x < 0 then
return -1
end
return 0
end
local enum_type_cache = {}
local enum_items = {}  -- [enum_type] = { [name] = item }
local enum_next = {}   -- [enum_type] = 下一个 Value
enum_item_mt = {
__index = nil, -- 下面设置成自身，让 :IsA() 能被查到
__tostring = function(self)
return "Enum." .. self.EnumType.Name .. "." .. self.Name
end,
IsA = function(self, other)
return other == self.EnumType
end,
}
enum_item_mt.__index = enum_item_mt
enum_type_mt = {
__index = function(self, k)
if type(k) ~= "string" then
return nil
end
local items = enum_items[self]
local it = items[k]
if it == nil then
local v = enum_next[self]
enum_next[self] = v + 1
it = setmetatable({ Name = k, Value = v, EnumType = self }, enum_item_mt)
items[k] = it
end
return it
end,
__tostring = function(self)
return "Enum." .. rawget(self, "Name")
end,
}
ENUM_MT_KIND[enum_item_mt] = "EnumItem"
ENUM_MT_KIND[enum_type_mt] = "Enum"
local Enum_mock = setmetatable({}, {
__index = function(_, k)
if type(k) ~= "string" then
return nil
end
local t = enum_type_cache[k]
if t == nil then
t = setmetatable({ Name = k }, enum_type_mt)
enum_type_cache[k] = t
enum_items[t] = {}
enum_next[t] = 0
end
return t
end,
})
env.Enum = Enum_mock
env.globals = {
game = env.game,
workspace = env:get_service("Workspace"),
Instance = env.Instance,
task = env.task,
wait = env.wait,
tick = env.tick,
os = env.os,
shared = shared,
spawn = env.task.spawn,
delay = env.task.delay,
typeof = typeof_fn,
warn = warn_fn,
getgenv = env.getgenv,
getgc = env.getgc,
hookfunction = env.hookfunction,
hookmetamethod = env.hookmetamethod,
getrawmetatable = env.getrawmetatable,
restorefunction = env.restorefunction,
setclipboard = env.setclipboard,
Enum = Enum_mock,
print = print,
string = g_string,
table = g_table,
math = g_math,
coroutine = coroutine,
utf8 = utf8,
pairs = pairs,
ipairs = ipairs,
next = next,
select = select,
type = type,
tostring = tostring,
tonumber = tonumber,
pcall = pcall,
xpcall = xpcall,
error = error,
assert = assert,
unpack = unpack_,
setmetatable = setmetatable,
getmetatable = getmetatable,
rawget = rawget,
rawset = rawset,
rawequal = rawequal,
collectgarbage = collectgarbage,
}
function env:reset()
self.requests = {}
self.errors = {}
self.instances = {}
self._queue = {}
self._head = 0
self._threads = {}
self._gc = {}
self._delays = {}
self._hooks = {}
self._keys = {}
self.gc_truncated = false
self.delays_truncated = false
self.flush_truncated = false
self.warnings = {}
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
clear_signal(st.attr_changed)
clear_signal(st.ancestry_changed)
clear_signal(st.destroying)
for _, sig in pairs(st.attr_signals) do
clear_signal(sig)
end
end
local function clear_instance_children(inst)
local st = STATE[inst]
if st == nil then
return
end
for i = 1, #st.children do
local c = STATE[st.children[i]]
if c ~= nil then
c.props.Parent = nil
end
end
st.children = {}
end
for _, svc in pairs(self.services) do
if type(svc) == "table" then
if STATE[svc] ~= nil then
clear_instance_children(svc)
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
if self.camera ~= nil then
clear_instance_signals(self.camera)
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
if opts ~= nil and type(opts) ~= "table" then
error("opts must be a table", 2)
end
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
local unk = g:GetService("TeleportService")
check("svc/unknown_stub", unk._stub == true and unk.Name == "TeleportService")
eq("svc/unknown_singleton", g:GetService("TeleportService"), unk)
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
do
local env = M.new()
local p4 = env.Instance.new("Part")
p4.Name = "P4"
local ro_ca, ro_ca_e = raises(function() p4.ChildAdded = 1 end)
check("selfcheck4/readonly_childadded",
ro_ca and string.find(ro_ca_e, "ChildAdded is read-only", 1, true) ~= nil, ro_ca_e)
local ro_cr, ro_cr_e = raises(function() p4.ChildRemoved = 1 end)
check("selfcheck4/readonly_childremoved",
ro_cr and string.find(ro_cr_e, "ChildRemoved is read-only", 1, true) ~= nil, ro_cr_e)
local ro_ac, ro_ac_e = raises(function() p4.AttributeChanged = 1 end)
check("selfcheck4/readonly_attributechanged",
ro_ac and string.find(ro_ac_e, "AttributeChanged is read-only", 1, true) ~= nil, ro_ac_e)
local ro_cn, ro_cn_e = raises(function() p4.ClassName = "Model" end)
check("selfcheck4/readonly_classname",
ro_cn and string.find(ro_cn_e, "ClassName is read-only", 1, true) ~= nil, ro_cn_e)
eq("selfcheck4/classname_intact", p4.ClassName, "Part")
check("selfcheck4/classname_isa_intact", p4:IsA("Part") and not p4:IsA("Model"))
local nm_bad, nm_bad_e = raises(function() p4.Name = 5 end)
check("selfcheck4/name_number_rejected",
nm_bad and string.find(nm_bad_e, "Name must be a string", 1, true) ~= nil, nm_bad_e)
local nm_nil, nm_nil_e = raises(function() p4.Name = nil end)
check("selfcheck4/name_nil_rejected",
nm_nil and string.find(nm_nil_e, "Name must be a string", 1, true) ~= nil, nm_nil_e)
eq("selfcheck4/name_intact", p4.Name, "P4")
p4.Name = "Renamed"
eq("selfcheck4/name_ok", p4.Name, "Renamed")
local env_b = M.new()
local fa = env.Instance.new("Folder")
local fb = env_b.Instance.new("Folder")
local xp, xp_e = raises(function() fa.Parent = fb end)
check("selfcheck4/cross_env_parent_rejected",
xp and string.find(xp_e, "another mock environment", 1, true) ~= nil, xp_e)
eq("selfcheck4/cross_env_parent_unchanged", fa.Parent, nil)
eq("selfcheck4/cross_env_parent_children", #fb:GetChildren(), 0)
local rec_ok, rec_e = raises(function() fa:FindFirstChild("x", "yes") end)
check("selfcheck4/ffc_recursive_type",
rec_ok and string.find(rec_e, "recursive must be a boolean", 1, true) ~= nil, rec_e)
eq("selfcheck4/ffc_recursive_nil_ok", fa:FindFirstChild("x"), nil)
eq("selfcheck4/ffc_recursive_bool_ok", fa:FindFirstChild("x", true), nil)
check("selfcheck4/isa_basepart",
env.Instance.new("Part"):IsA("BasePart") and env.Instance.new("MeshPart"):IsA("BasePart"))
check("selfcheck4/isa_pvinstance",
env.Instance.new("Model"):IsA("PVInstance") and env.Instance.new("Part"):IsA("PVInstance"))
check("selfcheck4/isa_seat",
env.Instance.new("Seat"):IsA("BasePart") and env.Instance.new("VehicleSeat"):IsA("BasePart"))
check("selfcheck4/isa_union_and_corner",
env.Instance.new("UnionOperation"):IsA("BasePart") and env.Instance.new("CornerWedgePart"):IsA("BasePart"))
check("selfcheck4/isa_gui_chain",
env.Instance.new("TextButton"):IsA("GuiButton") and env.Instance.new("TextButton"):IsA("GuiObject")
and env.Instance.new("TextButton"):IsA("GuiBase2d") and env.Instance.new("Frame"):IsA("GuiBase")
and env.Instance.new("ScreenGui"):IsA("LayerCollector"))
check("selfcheck4/isa_script_chain",
env.Instance.new("LocalScript"):IsA("LuaSourceContainer")
and env.Instance.new("Script"):IsA("LuaSourceContainer")
and env.Instance.new("ModuleScript"):IsA("LuaSourceContainer"))
check("selfcheck4/isa_clothing",
env.Instance.new("Shirt"):IsA("Clothing") and env.Instance.new("Pants"):IsA("Clothing")
and not env.Instance.new("Shirt"):IsA("Pants"))
local w4 = env.Instance.new("Folder")
local m4 = env.Instance.new("Model")
local part4 = env.Instance.new("Part")
part4.Name = "Deep"
part4.Parent = m4
m4.Parent = w4
check("selfcheck4/wia_direct", w4:FindFirstChildWhichIsA("Model") == m4)
eq("selfcheck4/wia_no_recursive", w4:FindFirstChildWhichIsA("BasePart"), nil)
check("selfcheck4/wia_recursive", w4:FindFirstChildWhichIsA("BasePart", true) == part4)
check("selfcheck4/wia_instance_class", w4:FindFirstChildWhichIsA("Instance") == m4)
local wia_bad, wia_bad_e = raises(function() w4:FindFirstChildWhichIsA("Part", 1) end)
check("selfcheck4/wia_bad_recursive",
wia_bad and string.find(wia_bad_e, "recursive must be a boolean", 1, true) ~= nil, wia_bad_e)
check("selfcheck4/wia_empty_name", (raises(function() w4:FindFirstChildWhichIsA("") end)))
local a4 = env.Instance.new("Part")
a4.Name = "AttrPart"
local fired4 = {}
local conn_ac = a4.AttributeChanged:Connect(function(n, v)
fired4[#fired4 + 1] = { n = n, v = v }
end)
local fired_speed = 0
local conn_as = a4:GetAttributeChangedSignal("Speed"):Connect(function()
fired_speed = fired_speed + 1
end)
eq("selfcheck4/attr_default_nil", a4:GetAttribute("Speed"), nil)
a4:SetAttribute("Speed", 12)
eq("selfcheck4/attr_get", a4:GetAttribute("Speed"), 12)
eq("selfcheck4/attr_changed_count", #fired4, 1)
eq("selfcheck4/attr_changed_name", fired4[1].n, "Speed")
eq("selfcheck4/attr_changed_value", fired4[1].v, 12)
eq("selfcheck4/attr_signal_count", fired_speed, 1)
a4:SetAttribute("Speed", 12)
eq("selfcheck4/attr_same_no_fire", #fired4, 1)
a4:SetAttribute("Label", "hi")
eq("selfcheck4/attr_other_fire", #fired4, 2)
eq("selfcheck4/attr_speed_signal_unchanged", fired_speed, 1)
a4:SetAttribute("On", true)
eq("selfcheck4/attr_bool", a4:GetAttribute("On"), true)
local snap4 = a4:GetAttributes()
eq("selfcheck4/attr_snapshot_speed", snap4.Speed, 12)
eq("selfcheck4/attr_snapshot_label", snap4.Label, "hi")
local snap_n = 0
for _ in pairs(snap4) do
snap_n = snap_n + 1
end
eq("selfcheck4/attr_snapshot_count", snap_n, 3)
snap4.Speed = 99
eq("selfcheck4/attr_snapshot_independent", a4:GetAttribute("Speed"), 12)
a4:SetAttribute("Speed", nil)
eq("selfcheck4/attr_nil_removes", a4:GetAttribute("Speed"), nil)
eq("selfcheck4/attr_nil_fire", #fired4, 4)
eq("selfcheck4/attr_nil_signal", fired_speed, 2)
local an_bad, an_bad_e = raises(function() a4:SetAttribute("", 1) end)
check("selfcheck4/attr_empty_name",
an_bad and string.find(an_bad_e, "attribute name", 1, true) ~= nil, an_bad_e)
local av_bad, av_bad_e = raises(function() a4:SetAttribute("Tbl", {}) end)
check("selfcheck4/attr_bad_value",
av_bad and string.find(av_bad_e, "attribute value must be", 1, true) ~= nil, av_bad_e)
eq("selfcheck4/attr_bad_value_not_set", a4:GetAttribute("Tbl"), nil)
check("selfcheck4/attr_get_empty_name", (raises(function() a4:GetAttribute("") end)))
check("selfcheck4/attr_signal_empty_name", (raises(function() a4:GetAttributeChangedSignal("") end)))
check("selfcheck4/attr_signal_returns_signal",
type(a4:GetAttributeChangedSignal("Speed").Connect) == "function")
a4:Destroy()
eq("selfcheck4/attr_conn_after_destroy", conn_ac.Connected, false)
eq("selfcheck4/attr_sig_conn_after_destroy", conn_as.Connected, false)
local ad_err, ad_e = raises(function() a4:SetAttribute("X", 1) end)
check("selfcheck4/attr_destroyed_set",
ad_err and string.find(ad_e, "destroyed instance", 1, true) ~= nil, ad_e)
local root4 = env.Instance.new("Folder")
root4.Name = "Root4"
root4:SetAttribute("Tag", "r")
local kid4 = env.Instance.new("Part")
kid4.Name = "Kid"
kid4.Transparency = 0.5
local grand4 = env.Instance.new("TextLabel")
grand4.Name = "Grand"
grand4.Text = "hi"
kid4.Parent = root4
grand4.Parent = kid4
local inst_before4 = #env.instances
local clone4 = root4:Clone()
check("selfcheck4/clone_is_new_instance", type(clone4) == "table" and clone4 ~= root4)
eq("selfcheck4/clone_class", clone4.ClassName, "Folder")
eq("selfcheck4/clone_name", clone4.Name, "Root4")
eq("selfcheck4/clone_parent_nil", clone4.Parent, nil)
eq("selfcheck4/clone_attr", clone4:GetAttribute("Tag"), "r")
eq("selfcheck4/clone_tracked_count", #env.instances - inst_before4, 3)
local ckids = clone4:GetChildren()
eq("selfcheck4/clone_child_count", #ckids, 1)
eq("selfcheck4/clone_child_name", ckids[1].Name, "Kid")
eq("selfcheck4/clone_child_prop", ckids[1].Transparency, 0.5)
check("selfcheck4/clone_child_parent", ckids[1].Parent == clone4)
local cg = ckids[1]:GetChildren()
eq("selfcheck4/clone_grand_name", cg[1].Name, "Grand")
eq("selfcheck4/clone_grand_text", cg[1].Text, "hi")
check("selfcheck4/clone_grand_parent", cg[1].Parent == ckids[1])
eq("selfcheck4/clone_orig_children", #root4:GetChildren(), 1)
ckids[1].Name = "Changed"
ckids[1]:SetAttribute("Tag", "c")
eq("selfcheck4/clone_independent_name", kid4.Name, "Kid")
eq("selfcheck4/clone_independent_attr", root4:GetAttribute("Tag"), "r")
eq("selfcheck4/clone_independent_grand", grand4.Text, "hi")
local ws4 = env:get_service("Workspace")
clone4.Parent = ws4
eq("selfcheck4/clone_reparent", clone4.Parent, ws4)
local dead4 = env.Instance.new("Part")
dead4:Destroy()
check("selfcheck4/clone_destroyed", (raises(function() dead4:Clone() end)))
local seen4 = 0
local env_on = M.new({ on_instance = function() seen4 = seen4 + 1 end })
local src_on = env_on.Instance.new("Folder")
local on_kid = env_on.Instance.new("Part")
on_kid.Parent = src_on
seen4 = 0
src_on:Clone()
eq("selfcheck4/clone_on_instance", seen4, 2)
local env_h = M.new()
env_h:route("https://mock.local/p4", function() return "real" end)
local hook4 = function() return "hooked" end
env_h.hookfunction(env_h.game.HttpGet, hook4)
env_h.hookfunction(env_h.game.HttpPost, hook4)
env_h.hookfunction(env_h.HttpService.GetAsync, hook4)
eq("selfcheck4/hook_multi_get", env_h.game:HttpGet("https://mock.local/p4"), "hooked")
eq("selfcheck4/hook_multi_post", env_h.game:HttpPost("https://mock.local/p4", "b"), "hooked")
eq("selfcheck4/hook_multi_getasync", env_h.HttpService:GetAsync("https://mock.local/p4"), "hooked")
eq("selfcheck4/hook_multi_restore", env_h.restorefunction(hook4), true)
eq("selfcheck4/hook_multi_after_get", env_h.game:HttpGet("https://mock.local/p4"), "real")
eq("selfcheck4/hook_multi_after_post", env_h.game:HttpPost("https://mock.local/p4", "b"), "real")
eq("selfcheck4/hook_multi_after_getasync", env_h.HttpService:GetAsync("https://mock.local/p4"), "real")
eq("selfcheck4/hook_multi_restore_twice", env_h.restorefunction(hook4), false)
check("selfcheck4/tick_base_nan", (raises(function() M.new({ tick_base = 0 / 0 }) end)))
check("selfcheck4/tick_base_string", (raises(function() M.new({ tick_base = "x" }) end)))
eq("selfcheck4/tick_base_ok", M.new({ tick_base = 1 }).tick_base, 1)
local env_g = M.new()
local g_inst = env_g.Instance.new("Part")
eq("selfcheck4/globals_typeof_instance", env_g.globals.typeof(g_inst), "Instance")
eq("selfcheck4/globals_typeof_table", env_g.globals.typeof({}), "table")
eq("selfcheck4/globals_typeof_number", env_g.globals.typeof(3), "number")
eq("selfcheck4/globals_typeof_nil", env_g.globals.typeof(nil), "nil")
check("selfcheck4/globals_string_lib",
type(env_g.globals.string) == "table" and env_g.globals.string.upper("ab") == "AB")
check("selfcheck4/globals_table_lib",
type(env_g.globals.table) == "table" and env_g.globals.table.concat({ "a", "b" }) == "ab")
check("selfcheck4/globals_math_lib",
type(env_g.globals.math) == "table" and env_g.globals.math.abs(-2) == 2)
check("selfcheck4/globals_pairs_ipairs_next",
env_g.globals.pairs == pairs and env_g.globals.ipairs == ipairs and env_g.globals.next == next)
check("selfcheck4/globals_type_tostring_tonumber",
env_g.globals.type(1) == "number" and env_g.globals.tostring(1) == "1"
and env_g.globals.tonumber("2") == 2)
check("selfcheck4/globals_pcall_error",
(function()
local ok = env_g.globals.pcall(function() env_g.globals.error("boom") end)
return ok == false
end)())
check("selfcheck4/globals_shared",
env_g.globals.shared == env_g.getgenv() and env_g.globals.shared == env_g.shared)
check("selfcheck4/globals_spawn_delay",
env_g.globals.spawn == env_g.task.spawn and env_g.globals.delay == env_g.task.delay)
check("selfcheck4/globals_print_meta",
env_g.globals.print == print and env_g.globals.setmetatable == setmetatable
and env_g.globals.rawget == rawget and env_g.globals.select == select)
env_g.globals.warn("hello", 7, true)
eq("selfcheck4/warn_count", #env_g.warnings, 1)
eq("selfcheck4/warn_arg_count", #env_g.warnings[1], 3)
eq("selfcheck4/warn_arg1", env_g.warnings[1][1], "hello")
eq("selfcheck4/warn_arg2", env_g.warnings[1][2], "7")
eq("selfcheck4/warn_arg3", env_g.warnings[1][3], "true")
env_g.globals.warn()
eq("selfcheck4/warn_noargs_count", #env_g.warnings, 2)
eq("selfcheck4/warn_noargs_len", #env_g.warnings[2], 0)
env_g:reset()
eq("selfcheck4/warn_reset", #env_g.warnings, 0)
local env_f = M.new()
eq("selfcheck4/flush_budget_default", env_f.flush_budget, 10000)
eq("selfcheck4/flush_truncated_default", env_f.flush_truncated, false)
local runs4 = 0
local function renew4()
runs4 = runs4 + 1
if runs4 < 10 then
env_f.task.spawn(renew4)
end
end
env_f.task.spawn(renew4)
env_f.flush_budget = 3
eq("selfcheck4/flush_budget_run1", env_f:flush(), 3)
eq("selfcheck4/flush_budget_runs1", runs4, 3)
eq("selfcheck4/flush_budget_truncated1", env_f.flush_truncated, true)
check("selfcheck4/flush_budget_pending1", env_f:pending() >= 1, env_f:pending())
eq("selfcheck4/flush_budget_run2", env_f:flush(), 3)
eq("selfcheck4/flush_budget_truncated2", env_f.flush_truncated, true)
env_f.flush_budget = 100
eq("selfcheck4/flush_budget_run3", env_f:flush(), 4)
eq("selfcheck4/flush_budget_runs_end", runs4, 10)
eq("selfcheck4/flush_budget_truncated3", env_f.flush_truncated, false)
eq("selfcheck4/flush_budget_pending_end", env_f:pending(), 0)
env_f.flush_budget = "x"
local fbad, fbad_e = raises(function() env_f:flush() end)
check("selfcheck4/flush_budget_bad_type",
fbad and string.find(fbad_e, "flush_budget must be a non-negative integer", 1, true) ~= nil, fbad_e)
env_f.flush_budget = -1
check("selfcheck4/flush_budget_negative", (raises(function() env_f:flush() end)))
env_f.flush_budget = 1.5
check("selfcheck4/flush_budget_float", (raises(function() env_f:flush() end)))
env_f.flush_budget = 0 / 0
check("selfcheck4/flush_budget_nan", (raises(function() env_f:flush() end)))
env_f.flush_budget = 0
env_f.task.spawn(function() end)
eq("selfcheck4/flush_budget_zero_runs", env_f:flush(), 0)
eq("selfcheck4/flush_budget_zero_truncated", env_f.flush_truncated, true)
eq("selfcheck4/flush_budget_zero_pending", env_f:pending(), 1)
env_f.flush_budget = 100
eq("selfcheck4/flush_explicit_limit_runs", env_f:flush(0), 0)
eq("selfcheck4/flush_explicit_limit_no_truncated", env_f.flush_truncated, false)
eq("selfcheck4/flush_budget_drain_after", env_f:flush(), 1)
env_f.flush_truncated = true
env_f:reset()
eq("selfcheck4/flush_truncated_reset", env_f.flush_truncated, false)
eq("selfcheck4/flush_budget_kept_by_reset", env_f.flush_budget, 100)
local env_k = M.new()
local pk_err, pk_e = raises(function() env_k:press_key("E", "yes") end)
check("selfcheck4/press_key_down_type",
pk_err and string.find(pk_e, "down must be a boolean", 1, true) ~= nil, pk_e)
env_k:press_key("E")
eq("selfcheck4/press_key_default_true",
env_k:get_service("UserInputService"):IsKeyDown("E"), true)
env_k:press_key("E", false)
eq("selfcheck4/press_key_false",
env_k:get_service("UserInputService"):IsKeyDown("E"), false)
end
do
local function has(err_s, needle)
return string.find(err_s, needle, 1, true) ~= nil
end
local env_r = M.new()
local ws_r = env_r.game:GetService("Workspace")
local rs_r = env_r.game:GetService("ReplicatedStorage")
local part_r = env_r.Instance.new("Part")
local lbl_r = env_r.Instance.new("TextLabel")
lbl_r.Parent = part_r
part_r.Parent = ws_r
local fold_r = env_r.Instance.new("Folder")
fold_r.Parent = rs_r
local added_r, removed_r = 0, 0
ws_r.ChildAdded:Connect(function() added_r = added_r + 1 end)
ws_r.ChildRemoved:Connect(function() removed_r = removed_r + 1 end)
eq("selfcheck5/reset_ws_before", #ws_r:GetChildren(), 1)
env_r:reset()
eq("selfcheck5/reset_ws_children_zero", #ws_r:GetChildren(), 0)
eq("selfcheck5/reset_rs_children_zero", #rs_r:GetChildren(), 0)
eq("selfcheck5/reset_part_detached", part_r.Parent, nil)
eq("selfcheck5/reset_fold_detached", fold_r.Parent, nil)
eq("selfcheck5/reset_part_subtree_kept", lbl_r.Parent, part_r)
eq("selfcheck5/reset_no_childremoved", removed_r, 0)
check("selfcheck5/reset_ws_same_table", env_r.game:GetService("Workspace") == ws_r)
local p2_r = env_r.Instance.new("Part")
p2_r.Parent = ws_r
eq("selfcheck5/reset_ws_usable", #ws_r:GetChildren(), 1)
eq("selfcheck5/reset_old_listener_gone", added_r, 0)
eq("selfcheck5/reset_part_not_readded", ws_r:GetChildren()[1], p2_r)
eq("selfcheck5/reset_instances_empty_after_add", #env_r.instances, 1)
local env_b = M.new()
local run_b = env_b.game:GetService("RunService")
local ok_p1, e_p1 = raises(function() run_b:BindToRenderStep("p", "abc", function() end) end)
check("selfcheck5/bind_prio_string", ok_p1 and has(e_p1, "finite number priority"), e_p1)
local ok_p2, e_p2 = raises(function() run_b:BindToRenderStep("p", nil, function() end) end)
check("selfcheck5/bind_prio_nil", ok_p2 and has(e_p2, "finite number priority"), e_p2)
local ok_p3, e_p3 = raises(function() run_b:BindToRenderStep("p", 0 / 0, function() end) end)
check("selfcheck5/bind_prio_nan", ok_p3 and has(e_p3, "finite number priority"), e_p3)
local ok_p4, e_p4 = raises(function() run_b:BindToRenderStep("p", math.huge, function() end) end)
check("selfcheck5/bind_prio_inf", ok_p4 and has(e_p4, "finite number priority"), e_p4)
local ok_p5, e_p5 = raises(function() run_b:BindToRenderStep("p", -math.huge, function() end) end)
check("selfcheck5/bind_prio_neginf", ok_p5 and has(e_p5, "finite number priority"), e_p5)
eq("selfcheck5/bind_bad_not_registered", #run_b._bound, 0)
local order_b = {}
run_b:BindToRenderStep("zero", 0, function() order_b[#order_b + 1] = "zero" end)
run_b:BindToRenderStep("neg", -5, function() order_b[#order_b + 1] = "neg" end)
run_b:BindToRenderStep("five", 5, function() order_b[#order_b + 1] = "five" end)
env_b:advance(0)
eq("selfcheck5/bind_order_first", order_b[1], "neg")
eq("selfcheck5/bind_order_second", order_b[2], "zero")
eq("selfcheck5/bind_order_third", order_b[3], "five")
run_b:UnbindFromRenderStep("zero")
order_b = {}
env_b:advance(0)
eq("selfcheck5/unbind_removed", #order_b, 2)
eq("selfcheck5/unbind_removed_first", order_b[1], "neg")
local ok_u1, e_u1 = raises(function() run_b:UnbindFromRenderStep(nil) end)
check("selfcheck5/unbind_nil", ok_u1 and has(e_u1, "non-empty name"), e_u1)
local ok_u2, e_u2 = raises(function() run_b:UnbindFromRenderStep("") end)
check("selfcheck5/unbind_empty", ok_u2 and has(e_u2, "non-empty name"), e_u2)
local ok_u3, e_u3 = raises(function() run_b:UnbindFromRenderStep(5) end)
check("selfcheck5/unbind_number", ok_u3 and has(e_u3, "non-empty name"), e_u3)
local env_c = M.new()
env_c.setclipboard("hi")
eq("selfcheck5/clip_ok", env_c.clipboard, "hi")
eq("selfcheck5/clip_writes_ok", env_c.clipboard_writes, 1)
local ok_c1, e_c1 = raises(function() env_c.setclipboard(nil) end)
check("selfcheck5/clip_nil", ok_c1 and has(e_c1, "setclipboard expects a string"), e_c1)
local ok_c2, e_c2 = raises(function() env_c.setclipboard({}) end)
check("selfcheck5/clip_table", ok_c2 and has(e_c2, "setclipboard expects a string"), e_c2)
local ok_c3, e_c3 = raises(function() env_c.setclipboard(5) end)
check("selfcheck5/clip_number", ok_c3 and has(e_c3, "setclipboard expects a string"), e_c3)
eq("selfcheck5/clip_unchanged", env_c.clipboard, "hi")
eq("selfcheck5/clip_writes_unchanged", env_c.clipboard_writes, 1)
local env_p = M.new()
local ok_k1, e_k1 = raises(function() env_p:press_key({}) end)
check("selfcheck5/key_table", ok_k1 and has(e_k1, "non-empty key name"), e_k1)
local ok_k2, e_k2 = raises(function() env_p:press_key("") end)
check("selfcheck5/key_empty", ok_k2 and has(e_k2, "non-empty key name"), e_k2)
local ok_k3, e_k3 = raises(function() env_p:press_key(nil) end)
check("selfcheck5/key_nil", ok_k3 and has(e_k3, "non-empty key name"), e_k3)
local ok_k4, e_k4 = raises(function() env_p:press_key(5) end)
check("selfcheck5/key_number", ok_k4 and has(e_k4, "non-empty key name"), e_k4)
local uis_p = env_p:get_service("UserInputService")
local began_p = 0
uis_p.InputBegan:Connect(function() began_p = began_p + 1 end)
env_p:press_key("F")
eq("selfcheck5/key_valid_fires", began_p, 1)
eq("selfcheck5/key_valid_down", uis_p:IsKeyDown("F"), true)
local env_n = M.new()
local lab_n = env_n.Instance.new("TextLabel")
lab_n.Text = "keep"
local ch_n, sig_n = 0, 0
lab_n.Changed:Connect(function() ch_n = ch_n + 1 end)
lab_n:GetPropertyChangedSignal("Text"):Connect(function() sig_n = sig_n + 1 end)
local ok_x1, e_x1 = raises(function() lab_n.Text = nil end)
check("selfcheck5/prop_nil_text", ok_x1 and has(e_x1, "cannot assign nil to property Text"), e_x1)
eq("selfcheck5/prop_nil_text_kept", lab_n.Text, "keep")
eq("selfcheck5/prop_nil_changed_zero", ch_n, 0)
eq("selfcheck5/prop_nil_signal_zero", sig_n, 0)
local ok_x2, e_x2 = raises(function() lab_n.Transparency = nil end)
check("selfcheck5/prop_nil_other", ok_x2 and has(e_x2, "cannot assign nil to property Transparency"), e_x2)
local ok_x3, e_x3 = raises(function() lab_n.Name = nil end)
check("selfcheck5/prop_name_nil_still_typed", ok_x3 and has(e_x3, "Name must be a string"), e_x3)
local ok_x4 = pcall(function() lab_n.Parent = nil end)
check("selfcheck5/prop_parent_nil_allowed", ok_x4)
local fold_n = env_n.Instance.new("Folder")
lab_n.Parent = fold_n
eq("selfcheck5/prop_parent_set_ok", lab_n.Parent, fold_n)
lab_n.Parent = nil
eq("selfcheck5/prop_parent_unset_ok", lab_n.Parent, nil)
local env_q = M.new()
local part_q = env_q.Instance.new("Part")
local attr_q, attrsig_q = 0, 0
part_q.AttributeChanged:Connect(function() attr_q = attr_q + 1 end)
part_q:GetAttributeChangedSignal("n"):Connect(function() attrsig_q = attrsig_q + 1 end)
part_q:SetAttribute("n", 0 / 0)
part_q:SetAttribute("n", 0 / 0)
eq("selfcheck5/nan_attr_once", attr_q, 1)
eq("selfcheck5/nan_attr_sig_once", attrsig_q, 1)
local nv = part_q:GetAttribute("n")
check("selfcheck5/nan_attr_read_nan", type(nv) == "number" and nv ~= nv)
part_q:SetAttribute("n", 1)
part_q:SetAttribute("n", 1)
eq("selfcheck5/nan_attr_to_number_fires", attr_q, 2)
local ch_q, sig_q = 0, 0
part_q.Changed:Connect(function() ch_q = ch_q + 1 end)
part_q:GetPropertyChangedSignal("Transparency"):Connect(function() sig_q = sig_q + 1 end)
part_q.Transparency = 0 / 0
part_q.Transparency = 0 / 0
eq("selfcheck5/nan_prop_changed_once", ch_q, 1)
eq("selfcheck5/nan_prop_sig_once", sig_q, 1)
part_q.Transparency = 0.5
part_q.Transparency = 0.5
eq("selfcheck5/nan_prop_to_number_fires", ch_q, 2)
check("selfcheck5/nan_prop_read_nan", (function()
part_q.Transparency = 0 / 0
local v = part_q.Transparency
return type(v) == "number" and v ~= v
end)())
local env_t = M.new()
local ok_t1, e_t1 = raises(function() env_t:advance(math.huge) end)
check("selfcheck5/advance_inf", ok_t1 and has(e_t1, "finite non-negative number"), e_t1)
eq("selfcheck5/advance_inf_now_kept", env_t.now, 0)
local ok_t2, e_t2 = raises(function() env_t.task.wait(math.huge) end)
check("selfcheck5/wait_inf", ok_t2 and has(e_t2, "finite non-negative number"), e_t2)
eq("selfcheck5/wait_inf_now_kept", env_t.now, 0)
local delay_ran = 0
local ok_t3, e_t3 = raises(function() env_t.task.delay(math.huge, function() delay_ran = delay_ran + 1 end) end)
check("selfcheck5/delay_inf", ok_t3 and has(e_t3, "finite non-negative number"), e_t3)
local ok_t4, e_t4 = raises(function() env_t.Instance.new("Folder"):WaitForChild("ghost", math.huge) end)
check("selfcheck5/wfc_inf", ok_t4 and has(e_t4, "finite non-negative number"), e_t4)
local ok_t5, e_t5 = raises(function() M.new({ tick_base = math.huge }) end)
check("selfcheck5/tick_base_inf", ok_t5 and has(e_t5, "finite number"), e_t5)
local ok_t6, e_t6 = raises(function() M.new({ tick_base = -math.huge }) end)
check("selfcheck5/tick_base_neginf", ok_t6 and has(e_t6, "finite number"), e_t6)
local ok_t7, e_t7 = raises(function() env_t:advance(-math.huge) end)
check("selfcheck5/advance_neginf", ok_t7 and has(e_t7, "finite non-negative number"), e_t7)
eq("selfcheck5/delays_not_queued_on_bad_delay", #env_t._delays, 0)
check("selfcheck5/finite_wait_ok", env_t.task.wait(0.25) == 0.25)
eq("selfcheck5/finite_wait_now", env_t.now, 0.25)
eq("selfcheck5/finite_advance_ok", env_t:advance(0.25), 0)
eq("selfcheck5/finite_advance_now", env_t.now, 0.5)
local env_s = M.new()
local ok_g1, e_g1 = raises(function() env_s:get_service(nil) end)
check("selfcheck5/get_service_nil", ok_g1 and has(e_g1, "get_service expects a non-empty string"), e_g1)
local ok_g2, e_g2 = raises(function() env_s:get_service(5) end)
check("selfcheck5/get_service_number", ok_g2 and has(e_g2, "get_service expects a non-empty string"), e_g2)
local ok_g3, e_g3 = raises(function() env_s:get_service("") end)
check("selfcheck5/get_service_empty", ok_g3 and has(e_g3, "get_service expects a non-empty string"), e_g3)
check("selfcheck5/get_service_valid", type(env_s:get_service("Workspace")) == "table")
local ok_g4, e_g4 = raises(function() env_s:register_service("X", 5) end)
check("selfcheck5/register_service_number", ok_g4 and has(e_g4, "register_service expects a service object"), e_g4)
local svc_s = { ping = function() return "pong" end }
eq("selfcheck5/register_service_ok", env_s:register_service("X2", svc_s), svc_s)
eq("selfcheck5/register_service_readback", env_s:get_service("X2"), svc_s)
local ok_s1, e_s1 = raises(function() M.sched.new(5) end)
check("selfcheck5/sched_opts_number", ok_s1 and has(e_s1, "opts must be a table"), e_s1)
local ok_s2, e_s2 = raises(function() M.sched.new("x") end)
check("selfcheck5/sched_opts_string", ok_s2 and has(e_s2, "opts must be a table"), e_s2)
eq("selfcheck5/sched_default_period", M.sched.new().period, 8)
eq("selfcheck5/sched_period_opt", M.sched.new({ period = 4 }).period, 4)
local sch_s = M.sched.new({ period = 2 })
eq("selfcheck5/sched_add_still_ok", sch_s:add(function() end), 1)
local env_f = M.new()
env_f.flush_budget = 2
for _ = 1, 5 do
env_f.task.spawn(function() end)
end
eq("selfcheck5/flush_budget_ran", env_f:flush(), 2)
eq("selfcheck5/flush_budget_flag_true", env_f.flush_truncated, true)
eq("selfcheck5/flush_explicit_ran", env_f:flush(1), 1)
eq("selfcheck5/flush_explicit_flag_false", env_f.flush_truncated, false)
eq("selfcheck5/flush_budget_rest", env_f:flush(), 2)
end
do
local e = M.new()
local g = e.globals
local chunk = load("return type(string.split)..':'..type(typeof)..':'..type(warn)", "t", "t", g)
eq("selfcheck6A/chunk_env_load", chunk ~= nil and select(2, pcall(chunk)) or "nil",
"function:function:function")
local c2 = load("local d = os.date('%Y') return type(d)..':'..type(table)..':'..type(Enum.KeyCode.E)", "t", "t", g)
eq("selfcheck6A/chunk_os_enum", c2 ~= nil and select(2, pcall(c2)) or "nil", "string:table:table")
eq("selfcheck6A/chunk_env_isolated", select(2, pcall(load("return x", "t", "t", {}))), nil)
check("selfcheck6A/os_fields", type(e.os.time) == "function" and type(e.os.clock) == "function"
and type(e.os.date) == "function")
eq("selfcheck6A/os_time", e.os.time(), math.floor(e.tick_base))
e:advance(1.5)
eq("selfcheck6A/os_clock", e.os.clock(), 1.5)
eq("selfcheck6A/os_time_after_advance", e.os.time(), math.floor(e.tick_base + 1.5))
eq("selfcheck6A/os_date_year", e.os.date("%Y", 1700000000), os.date("%Y", 1700000000))
eq("selfcheck6A/os_date_now_default", e.os.date("%Y-%m-%d", e.os.time()),
os.date("%Y-%m-%d", math.floor(e.tick_base + e.now)))
check("selfcheck6A/os_date_fmt_err", (raises(function() e.os.date(1) end)))
check("selfcheck6A/os_date_time_err", (raises(function() e.os.date("%Y", "x") end)))
check("selfcheck6A/os_date_nan_err", (raises(function() e.os.date("%Y", 0 / 0) end)))
local sp = g.string.split
local p1 = sp("a,b,c")
check("selfcheck6A/split_default", #p1 == 3 and p1[1] == "a" and p1[2] == "b" and p1[3] == "c")
local p2 = sp("a::b::c", "::")
check("selfcheck6A/split_multi", #p2 == 3 and p2[2] == "b")
local p3 = sp("a,b,c", ",", 1)
check("selfcheck6A/split_maxparts", #p3 == 2 and p3[2] == "b,c")
local p4 = sp("abc", "")
check("selfcheck6A/split_empty_sep", #p4 == 3 and p4[1] == "a" and p4[3] == "c")
local p5 = sp("abc", ",")
check("selfcheck6A/split_no_sep", #p5 == 1 and p5[1] == "abc")
local p6 = sp("a.b", ".") -- 字面量分隔符，不是模式匹配
check("selfcheck6A/split_literal", #p6 == 2 and p6[1] == "a" and p6[2] == "b")
local p7 = sp("x=a", "=")
check("selfcheck6A/split_plain_find", p7[2] == "a")
check("selfcheck6A/split_err_str", (raises(function() sp(1) end)))
check("selfcheck6A/split_err_sep", (raises(function() sp("a", 1) end)))
check("selfcheck6A/split_err_max", (raises(function() sp("a", ",", -1) end)))
local tf = g.table.find
eq("selfcheck6A/find_hit", tf({ "a", "b", "c" }, "b"), 2)
eq("selfcheck6A/find_miss", tf({ "a" }, "z"), nil)
eq("selfcheck6A/find_init", tf({ "a", "b", "a" }, "a", 2), 3)
eq("selfcheck6A/find_nil_value", tf({ "a", nil, "b" }, "b"), 3)
check("selfcheck6A/find_err_table", (raises(function() tf("x", 1) end)))
check("selfcheck6A/find_err_init", (raises(function() tf({}, 1, "x") end)))
local cr = g.table.create(3, "x")
check("selfcheck6A/table_create", #cr == 3 and cr[1] == "x" and cr[3] == "x")
check("selfcheck6A/table_create_err", (raises(function() g.table.create(-1) end)))
local ct = { a = 1, b = 2 }
g.table.clear(ct)
eq("selfcheck6A/table_clear", next(ct), nil)
check("selfcheck6A/table_clear_err", (raises(function() g.table.clear(1) end)))
local mc = g.math.clamp
eq("selfcheck6A/clamp_hi", mc(5, 1, 3), 3)
eq("selfcheck6A/clamp_lo", mc(-2, 0, 3), 0)
eq("selfcheck6A/clamp_mid", mc(2, 0, 3), 2)
check("selfcheck6A/clamp_err_range", (raises(function() mc(1, 5, 2) end)))
check("selfcheck6A/clamp_err_type", (raises(function() mc("x", 1, 2) end)))
eq("selfcheck6A/round_pos", g.math.round(2.5), 3)
eq("selfcheck6A/round_neg", g.math.round(-2.5), -3)
eq("selfcheck6A/round_down", g.math.round(2.4), 2)
eq("selfcheck6A/sign_pos", g.math.sign(4), 1)
eq("selfcheck6A/sign_neg", g.math.sign(-4), -1)
eq("selfcheck6A/sign_zero", g.math.sign(0), 0)
check("selfcheck6A/stdlib_isolated", g.string ~= string and rawget(string, "split") == nil
and rawget(table, "find") == nil and rawget(math, "clamp") == nil
and g.string.sub == string.sub and g.table.insert == table.insert and g.math.floor == math.floor)
check("selfcheck6A/globals_no_pollute", g.game == e.game and g.Instance == e.Instance
and g.workspace == e.game:GetService("Workspace") and getmetatable(g) == nil
and rawget(g, "__index") == nil and g.io == nil and g.loadstring == nil
and g.dofile == nil and g.require == nil and g.load == nil)
local en = g.Enum
check("selfcheck6A/enum_present", en ~= nil and e.Enum == en)
local kc = en.KeyCode
check("selfcheck6A/enum_type", kc ~= nil and kc.Name == "KeyCode")
local ke = kc.E
check("selfcheck6A/enum_item", ke ~= nil and ke.Name == "E" and type(ke.Value) == "number"
and ke.EnumType == kc)
check("selfcheck6A/enum_same_item", kc.E == kc.E and kc.E ~= kc.F)
check("selfcheck6A/enum_reuse_type", en.KeyCode == kc)
check("selfcheck6A/enum_isa", ke:IsA(kc) == true and ke:IsA(en.UserInputType) == false)
eq("selfcheck6A/enum_item_tostring", tostring(ke), "Enum.KeyCode.E")
eq("selfcheck6A/enum_type_tostring", tostring(kc), "Enum.KeyCode")
check("selfcheck6A/enum_other_env_isolated", M.new().Enum.KeyCode.E ~= ke)
check("selfcheck6A/coroutine_table", type(g.coroutine) == "table" and type(g.coroutine.create) == "function")
end
do
local e = M.new()
local g = e.game
local names = { "Players", "Workspace", "ReplicatedStorage", "RunService", "UserInputService" }
for _, n in ipairs(names) do
local a = g:GetService(n)
local b = g:GetService(n)
check("selfcheck6B/service_same_" .. n, a == b and g[n] == a and g:GetService(n) ~= nil)
end
check("selfcheck6B/unknown_stub", g:GetService("TeleportService")._stub == true
and g:GetService("TeleportService") == g:GetService("TeleportService")
and g:GetService("TeleportService").Name == "TeleportService")
check("selfcheck6B/service_err_empty", (raises(function() g:GetService("") end)))
check("selfcheck6B/service_err_nil", (raises(function() g:GetService(nil) end)))
check("selfcheck6B/service_err_type", (raises(function() g:GetService(1) end)))
local players = g:GetService("Players")
check("selfcheck6B/players_localplayer", players.LocalPlayer ~= nil
and players.LocalPlayer.Name == "LocalPlayer" and players.LocalPlayer.DisplayName == "LocalPlayer"
and players.LocalPlayer.UserId == 1 and players.LocalPlayer:IsA("Player"))
local list = players:GetPlayers()
check("selfcheck6B/players_list", #list == 1 and list[1] == players.LocalPlayer)
local char = e.Instance.new("Model")
local hum = e.Instance.new("Part")
hum.Parent = char
check("selfcheck6B/players_from_character", players:GetPlayerFromCharacter(players.LocalPlayer) == players.LocalPlayer
and players:GetPlayerFromCharacter(char) == nil)
local ws = g:GetService("Workspace")
local cam = ws.CurrentCamera
check("selfcheck6B/camera_exists", cam ~= nil and cam.ClassName == "Camera"
and cam:IsA("Camera") and cam:IsA("PVInstance") and cam:IsA("Instance")
and e.camera == cam)
check("selfcheck6B/camera_cframe", type(cam.CFrame) == "table" and type(cam.CFrame.Position) == "table"
and type(cam.Position) == "table")
cam.Position = { X = 1, Y = 2, Z = 3 }
check("selfcheck6B/camera_position_set", cam.Position.X == 1 and cam.Position.Y == 2 and cam.Position.Z == 3)
cam:LookAt({ X = 10, Y = 20, Z = 30 })
check("selfcheck6B/camera_lookat", cam.CFrame.lookAt.X == 10 and cam.CFrame.Position.Z == 3)
check("selfcheck6B/camera_lookat_err", (raises(function() cam:LookAt("x") end)))
local tracked = false
for i = 1, #e.instances do
if e.instances[i] == cam then
tracked = true
end
end
check("selfcheck6B/camera_not_tracked", tracked == false and #e.instances == 2)
local rs = g:GetService("RunService")
check("selfcheck6B/runservice_flags", rs:IsClient() == true and rs:IsServer() == false
and rs:IsStudio() == false and rs:IsRunning() == true)
check("selfcheck6B/runservice_signals", rs.Heartbeat ~= nil and rs.RenderStepped ~= nil and rs.Stepped ~= nil
and type(rs.BindToRenderStep) == "function" and type(rs.UnbindFromRenderStep) == "function")
local uis = g:GetService("UserInputService")
check("selfcheck6B/uis_fields", uis.InputBegan ~= nil and uis.InputEnded ~= nil and uis.InputChanged ~= nil
and type(uis.IsKeyDown) == "function" and type(uis.GetFocusedTextBox) == "function"
and uis.MouseEnabled == true and uis.TouchEnabled == false and uis.KeyboardEnabled == true)
e:reset()
check("selfcheck6B/reset_keeps_camera", g:GetService("Workspace") == ws
and g:GetService("Workspace").CurrentCamera == cam and e:get_service("Players") == players)
end
do
local e = M.new()
local I = e.Instance
local box1 = I.new("Folder")
box1.Name = "Box1"
local box2 = I.new("Folder")
box2.Name = "Box2"
local child = I.new("Part")
child.Name = "Child"
local grand = I.new("Part")
grand.Name = "Grand"
grand.Parent = child
child.Parent = box1
check("selfcheck6C/readonly_ancestry", (raises(function() child.AncestryChanged = 1 end)))
check("selfcheck6C/readonly_destroying", (raises(function() child.Destroying = 1 end)))
check("selfcheck6C/signals_exist", child.AncestryChanged ~= nil and child.Destroying ~= nil
and type(child.AncestryChanged.Connect) == "function"
and child.AncestryChanged ~= box1.AncestryChanged)
local log = {}
box1.ChildRemoved:Connect(function(inst) log[#log + 1] = "ChildRemoved:" .. inst.Name end)
box2.ChildAdded:Connect(function(inst) log[#log + 1] = "ChildAdded:" .. inst.Name end)
child:GetPropertyChangedSignal("Parent"):Connect(function()
log[#log + 1] = "ParentSignal"
end)
child.Changed:Connect(function(p) log[#log + 1] = "Changed:" .. tostring(p) end)
local anc = {}
child.AncestryChanged:Connect(function(inst, p)
anc[#anc + 1] = inst.Name .. ">" .. (p ~= nil and p.Name or "nil")
end)
grand.AncestryChanged:Connect(function(inst, p)
anc[#anc + 1] = "g:" .. inst.Name .. ">" .. (p ~= nil and p.Name or "nil")
end)
child.Parent = box2
eq("selfcheck6C/reparent_order",
table.concat(log, ","), "ChildRemoved:Child,ChildAdded:Child,ParentSignal,Changed:Parent")
eq("selfcheck6C/ancestry_fires", table.concat(anc, ","), "Child>Box2,g:Grand>Box2")
anc = {}
child.Parent = nil
eq("selfcheck6C/ancestry_detach", table.concat(anc, ","), "Child>nil,g:Grand>nil")
child.Parent = box2
anc = {}
local tid = 0
local conn = child.AncestryChanged:Connect(function() tid = tid + 1 end)
child.Parent = box2
eq("selfcheck6C/same_parent_no_ancestry", tid, 0)
conn.Disconnect()
local p = I.new("Part")
eq("selfcheck6C/tag_empty", #p:GetTags(), 0)
check("selfcheck6C/tag_has_false", p:HasTag("x") == false)
p:AddTag("b")
p:AddTag("a")
p:AddTag("a")
local tags = p:GetTags()
check("selfcheck6C/tags_sorted", #tags == 2 and tags[1] == "a" and tags[2] == "b" and p:HasTag("a"))
p:RemoveTag("a")
check("selfcheck6C/tag_removed", p:HasTag("a") == false and #p:GetTags() == 1 and p:GetTags()[1] == "b")
p:RemoveTag("nope")
eq("selfcheck6C/tag_remove_noop", #p:GetTags(), 1)
check("selfcheck6C/tag_add_err_empty", (raises(function() p:AddTag("") end)))
check("selfcheck6C/tag_add_err_type", (raises(function() p:AddTag(1) end)))
check("selfcheck6C/tag_has_err", (raises(function() p:HasTag(nil) end)))
check("selfcheck6C/tag_remove_err", (raises(function() p:RemoveTag("") end)))
local clone = p:Clone()
check("selfcheck6C/clone_tags", clone:HasTag("b") and #clone:GetTags() == 1)
clone:AddTag("c")
check("selfcheck6C/clone_tags_independent", p:HasTag("c") == false and clone:HasTag("c"))
local holder = I.new("Folder")
local k1, k2 = I.new("Part"), I.new("Part")
local k1kid = I.new("Part")
k1kid.Parent = k1
k1.Parent = holder
k2.Parent = holder
holder:ClearAllChildren()
check("selfcheck6C/clear_all_children", #holder:GetChildren() == 0 and k1:IsDestroyed()
and k2:IsDestroyed() and k1kid:IsDestroyed() and holder:IsDestroyed() == false)
check("selfcheck6C/add_tag_destroyed_err", (raises(function() k1:AddTag("x") end)))
local par = I.new("Folder")
par.Name = "Par"
local ch = I.new("Part")
ch.Name = "Ch"
ch.Parent = par
local chkid = I.new("Part")
chkid.Name = "Kid"
chkid.Parent = ch
local dlog = {}
par.Destroying:Connect(function() dlog[#dlog + 1] = "D:Par" end)
ch.Destroying:Connect(function() dlog[#dlog + 1] = "D:Ch" end)
chkid.Destroying:Connect(function() dlog[#dlog + 1] = "D:Kid" end)
ch.AncestryChanged:Connect(function(inst, np)
dlog[#dlog + 1] = "A:Ch:" .. tostring(np)
end)
chkid.AncestryChanged:Connect(function(inst, np)
dlog[#dlog + 1] = "A:Kid:" .. tostring(np)
end)
par:Destroy()
eq("selfcheck6C/destroy_signal_order", table.concat(dlog, ","),
"D:Par,D:Ch,D:Kid,A:Kid:nil,A:Ch:nil")
check("selfcheck6C/destroy_signals_cleared", ch.Destroying:Count() == 0
and ch.AncestryChanged:Count() == 0 and chkid.Destroying:Count() == 0
and chkid.AncestryChanged:Count() == 0)
check("selfcheck6C/destroy_parent_detached", #par:GetChildren() == 0 and ch:IsDestroyed()
and chkid:IsDestroyed() and ch.Parent == nil)
end
do
local e = M.new()
local ran = {}
local co = e.task.spawn(function(x, y) ran[#ran + 1] = x .. y end, "a", "b")
check("selfcheck6D/spawn_returns_thread", type(co) == "thread")
eq("selfcheck6D/spawn_queued", e:pending(), 1)
e:flush()
check("selfcheck6D/spawn_ran", #ran == 1 and ran[1] == "ab")
check("selfcheck6D/cancel_after_ran", e.task.cancel(co) == false)
check("selfcheck6D/cancel_err_type", (raises(function() e.task.cancel("x") end)))
check("selfcheck6D/cancel_err_nil", (raises(function() e.task.cancel(nil) end)))
check("selfcheck6D/cancel_unknown_thread", e.task.cancel(coroutine.create(function() end)) == false)
local hit = 0
local co2 = e.task.spawn(function() hit = hit + 1 end)
check("selfcheck6D/cancel_returns_true", e.task.cancel(co2) == true)
check("selfcheck6D/cancel_twice_false", e.task.cancel(co2) == false)
e:flush()
eq("selfcheck6D/cancelled_spawn_skipped", hit, 0)
eq("selfcheck6D/cancelled_queue_drained", e:pending(), 0)
local co3 = e.task.defer(function() hit = hit + 10 end)
check("selfcheck6D/defer_is_thread", type(co3) == "thread")
e:flush()
eq("selfcheck6D/defer_ran", hit, 10)
local d1, d2 = 0, 0
local t1 = e.task.delay(5, function() d1 = d1 + 1 end)
check("selfcheck6D/delay_returns_thread", type(t1) == "thread")
e:advance(4)
eq("selfcheck6D/delay_not_due", d1, 0)
check("selfcheck6D/cancel_pending_delay", e.task.cancel(t1) == true)
e:advance(2)
eq("selfcheck6D/delay_cancelled", d1, 0)
local t2 = e.task.delay(1, function() d2 = d2 + 1 end)
e:advance(1)
eq("selfcheck6D/delay_fired", d2, 1)
check("selfcheck6D/cancel_fired_delay", e.task.cancel(t2) == false)
local t3 = e.task.delay(10, function() end)
e:reset()
check("selfcheck6D/reset_clears_threads", e.task.cancel(t3) == false)
end
do
local e = M.new()
local g = e.globals
local function contains(s, needle)
return type(s) == "string" and string.find(s, needle, 1, true) ~= nil
end
local ok_bad, err_bad = pcall(e.hookfunction, print, function() end)
check("selfcheck6E/unhookable_err", (not ok_bad)
and contains(err_bad, "hookfunction: target is not a hookable mock API function"))
local ok_bad2, err_bad2 = pcall(e.hookfunction, function() end, function() end)
check("selfcheck6E/unhookable_plain_fn_err", (not ok_bad2)
and contains(err_bad2, "hookfunction: target is not a hookable mock API function"))
local ok_bad3, err_bad3 = pcall(e.hookfunction, e.tick, 123)
check("selfcheck6E/hook_not_function_err", (not ok_bad3)
and contains(err_bad3, "hookfunction expects a function hook"))
local real_tick = e.tick()
local hookA = function() return 111 end
local hookB = function() return 222 end
local prev1 = e.hookfunction(e.tick, hookA)
check("selfcheck6E/hook_returns_old", prev1 ~= hookA and type(prev1) == "function")
eq("selfcheck6E/hook_effect", e.tick(), 111)
local prev2 = e.hookfunction(e.tick, hookB)
eq("selfcheck6E/hook_chain_old", prev2, hookA)
eq("selfcheck6E/hook_chain_effect", e.tick(), 222)
eq("selfcheck6E/restore_ok", e.restorefunction(hookB), true)
check("selfcheck6E/restore_back", type(e.tick()) == "number" and e.tick() >= real_tick)
check("selfcheck6E/restore_old_hook_false", e.restorefunction(hookA) == false)
local hookNew = function(cls) return "stub-new:" .. tostring(cls) end
e.hookfunction(e.Instance.new, hookNew)
eq("selfcheck6E/hook_instance_new", e.Instance.new("Part"), "stub-new:Part")
e.restorefunction(hookNew)
check("selfcheck6E/restore_instance_new", e.Instance.new("Part").ClassName == "Part")
check("selfcheck6E/getgenv_same_table", e.getgenv() == e.shared)
e.getgenv().flag = "gg"
eq("selfcheck6E/getgenv_write_visible", e.shared.flag, "gg")
e.shared.flag2 = 7
eq("selfcheck6E/shared_write_visible", e.getgenv().flag2, 7)
local inst = e.Instance.new("Part")
inst.Name = "MT"
eq("selfcheck6E/getrawmetatable", e.getrawmetatable(inst), getmetatable(inst))
e.setclipboard("abc")
eq("selfcheck6E/setclipboard", e.clipboard, "abc")
local gc = e.getgc()
check("selfcheck6E/getgc_list", type(gc) == "table" and #gc >= 1)
local e2 = M.new()
local o = setmetatable({}, { __index = function() return "base" end })
local old_idx = e.hookmetamethod(o, "__index", function() return "h1" end)
check("selfcheck6E/mt_old_fn", type(old_idx) == "function")
eq("selfcheck6E/mt_effect1", o.anything, "h1")
local old2 = e.hookmetamethod(o, "__index", function() return "h2" end)
check("selfcheck6E/mt_old_is_fn", type(old2) == "function" and old2 ~= old_idx)
eq("selfcheck6E/mt_effect2", o.anything, "h2")
eq("selfcheck6E/mt_hooks_count", #e._mthooks, 2)
e:reset()
eq("selfcheck6E/mt_reset_restores", o.anything, "base")
eq("selfcheck6E/mt_reset_clears", #e._mthooks, 0)
local e3, e4 = M.new(), M.new()
local x3, x4 = e3.Instance.new("Part"), e4.Instance.new("Part")
x3.Name, x4.Name = "X3", "X4"
e3.hookmetamethod(x3, "__index", function() return "hooked" end)
eq("selfcheck6E/mt_env_local", x3.Foo, "hooked")
eq("selfcheck6E/mt_env_other_ok", x4.Name, "X4")
eq("selfcheck6E/mt_env_other_method", x4:IsA("Part"), true)
check("selfcheck6E/mt_mtables_differ", e3.getrawmetatable(x3) ~= e4.getrawmetatable(x4))
end
do
local e = M.new()
local ts = e.game:GetService("TweenService")
check("selfcheck6F/tween_service", ts ~= nil and ts._stub == nil and type(ts.Create) == "function")
local part = e.Instance.new("Part")
part.Name = "T"
local done = {}
local tw = ts:Create(part, { Time = 1 }, { Name = "Tw", Transparency = 0.5 })
check("selfcheck6F/tween_shape", tw ~= nil and tw.Instance == part and tw.Completed ~= nil
and type(tw.Play) == "function" and type(tw.Cancel) == "function" and type(tw.Pause) == "function")
tw.Completed:Connect(function(state) done[#done + 1] = state end)
tw:Play()
eq("selfcheck6F/tween_play_applies", part.Name, "Tw")
eq("selfcheck6F/tween_play_prop", part.Transparency, 0.5)
check("selfcheck6F/tween_completed", #done == 1 and done[1] == "Completed")
local tw2 = ts:Create(part, {}, { Name = "Late" })
local done2 = 0
tw2.Completed:Connect(function() done2 = done2 + 1 end)
tw2:Cancel()
tw2:Play()
eq("selfcheck6F/tween_cancel_no_apply", part.Name, "Tw")
eq("selfcheck6F/tween_cancel_no_completed", done2, 0)
check("selfcheck6F/tween_pause", tw2:Pause() == nil)
check("selfcheck6F/tween_bad_inst", (raises(function() ts:Create(1, {}, {}) end)))
check("selfcheck6F/tween_bad_info", (raises(function() ts:Create(part, 1, {}) end)))
check("selfcheck6F/tween_bad_goal", (raises(function() ts:Create(part, {}, 1) end)))
local tw3 = ts:Create(part, {}, { ClassName = "X" })
check("selfcheck6F/tween_play_skips_readonly", tw3:Play() == nil and part.ClassName == "Part")
local re = e.Instance.new("RemoteEvent")
re.Name = "RE"
local got = {}
re.OnServerEvent:Connect(function(pl, a, b)
got[#got + 1] = "S:" .. tostring(pl and pl.Name) .. ":" .. tostring(a) .. ":" .. tostring(b)
end)
re.OnClientEvent:Connect(function(a) got[#got + 1] = "C:" .. tostring(a) end)
check("selfcheck6F/remote_event_api", type(re.FireServer) == "function"
and type(re.FireClient) == "function" and type(re.FireAllClients) == "function"
and re.OnClientEvent ~= nil and re.OnServerEvent ~= nil)
re:FireServer("x", 1)
eq("selfcheck6F/remote_event_fireserver", got[1], "S:LocalPlayer:x:1")
re:FireClient(nil, "y")
eq("selfcheck6F/remote_event_fireclient", got[2], "C:y")
re:FireAllClients("z")
eq("selfcheck6F/remote_event_fireall", got[3], "C:z")
check("selfcheck6F/remote_event_isa", re:IsA("RemoteEvent") and re:IsA("Instance"))
local re2 = e.Instance.new("RemoteEvent")
re2:Destroy()
check("selfcheck6F/remote_event_destroyed_err", (raises(function() re2:FireServer("a") end)))
local rf = e.Instance.new("RemoteFunction")
eq("selfcheck6F/remote_function_no_cb", rf:InvokeServer(1), nil)
rf.OnServerInvoke = function(player, a, b) return tostring(a * b) .. ":" .. player.Name end
eq("selfcheck6F/remote_function_invoke_server", rf:InvokeServer(3, 4), "12:LocalPlayer")
eq("selfcheck6F/remote_function_invoke_client_nil", rf:InvokeClient(nil, 1), nil)
rf.OnClientInvoke = function(a) return a * 2 end
eq("selfcheck6F/remote_function_invoke_client", rf:InvokeClient(nil, 5), 10)
check("selfcheck6F/remote_function_isa", rf:IsA("RemoteFunction"))
local ty = e.globals.typeof
eq("selfcheck6F/typeof_instance", ty(part), "Instance")
eq("selfcheck6F/typeof_table", ty({}), "table")
eq("selfcheck6F/typeof_func", ty(print), "function")
eq("selfcheck6F/typeof_nil", ty(nil), "nil")
local before = #e.warnings
e.globals.warn("w", 1)
check("selfcheck6F/warn_recorded", #e.warnings == before + 1
and e.warnings[#e.warnings][1] == "w" and e.warnings[#e.warnings][2] == "1")
end
do
local e = M.new()
local ok_str, err_str = pcall(e.hookmetamethod, "abc", "__index", function() return "X" end)
check("selfcheck7/hook_mt_string_rejected", not ok_str and string.find(tostring(err_str), "table object", 1, true) ~= nil)
check("selfcheck7/host_string_intact", ("abc").sub ~= nil and ("abc").sub("abc", 1, 1) == "a")
local ok_num = pcall(e.hookmetamethod, 1, "__index", function() end)
check("selfcheck7/hook_mt_number_rejected", not ok_num)
local ok_shared_mt = pcall(e.hookmetamethod, setmetatable({}, getmetatable("")), "__index", function() end)
check("selfcheck7/hook_mt_host_mt_table_rejected", not ok_shared_mt)
local other = M.new()
local oi = other.Instance.new("Part")
local ok_cross, err_cross = pcall(e.hookmetamethod, oi, "__index", function() return "X" end)
check("selfcheck7/hook_mt_cross_env_rejected", not ok_cross
and string.find(tostring(err_cross), "another mock environment", 1, true) ~= nil)
eq("selfcheck7/hook_mt_cross_env_untouched", oi.Name, "Part")
local mi = e.Instance.new("Part")
local old_idx7 = e.hookmetamethod(mi, "__index", function(_, k) return "h:" .. tostring(k) end)
eq("selfcheck7/hook_mt_own_effect", mi.Foo, "h:Foo")
e:reset()
eq("selfcheck7/hook_mt_own_restored", mi.Name, "Part")
local re = M.new()
local re7 = re.Instance.new("RemoteEvent")
local orig_hits, clone_hits = 0, 0
re7.OnClientEvent:Connect(function() orig_hits = orig_hits + 1 end)
re7.OnServerEvent:Connect(function() orig_hits = orig_hits + 10 end)
local re7c = re7:Clone()
check("selfcheck7/clone_remote_signals_fresh", re7c.OnClientEvent ~= re7.OnClientEvent
and re7c.OnServerEvent ~= re7.OnServerEvent)
re7c.OnClientEvent:Connect(function() clone_hits = clone_hits + 1 end)
re7c:FireClient(nil, 1)
eq("selfcheck7/clone_remote_own_listener", clone_hits, 1)
eq("selfcheck7/clone_remote_orig_not_called", orig_hits, 0)
re7c:Destroy()
re7:FireClient(nil, 2)
eq("selfcheck7/clone_destroy_keeps_orig_listener", orig_hits, 1)
re7:FireServer("x")
eq("selfcheck7/clone_destroy_keeps_orig_serversig", orig_hits, 11)
local cam = re.workspace.CurrentCamera
local cam2 = cam:Clone()
check("selfcheck7/clone_camera_cframe_copied", cam2.CFrame ~= cam.CFrame
and cam2.CFrame.Position ~= cam.CFrame.Position
and cam2.Position ~= cam.Position
and cam2.CFrame.Position.X == cam.CFrame.Position.X
and cam2.Position.X == cam.Position.X)
cam2.CFrame.Position.X = 999
check("selfcheck7/clone_camera_cframe_isolated", cam.CFrame.Position.X ~= 999)
local p7 = e.Instance.new("Part")
p7:AddTag("keep")
p7:Destroy()
local ok_rm, err_rm = pcall(p7.RemoveTag, p7, "keep")
check("selfcheck7/remove_tag_destroyed_err", not ok_rm
and string.find(tostring(err_rm), "remove tag on a destroyed instance", 1, true) ~= nil)
check("selfcheck7/destroyed_tag_kept", p7:HasTag("keep") == true and #p7:GetTags() == 1)
eq("selfcheck7/os_date_float_floors", e.os.date("%Y", 1700000000.9), e.os.date("%Y", 1700000000))
check("selfcheck7/os_date_huge_err", (raises(function() e.os.date("%Y", math.huge) end)))
check("selfcheck7/os_date_neginf_err", (raises(function() e.os.date("%Y", -math.huge) end)))
local ts7 = e.game:GetService("TweenService")
local dead7 = e.Instance.new("Part")
dead7:Destroy()
check("selfcheck7/tween_create_destroyed_err", (raises(function() ts7:Create(dead7, {}, { Name = "x" }) end)))
local e8 = M.new()
local cam8 = e8.workspace.CurrentCamera
local cam_hits = 0
cam8.Changed:Connect(function() cam_hits = cam_hits + 1 end)
cam8:GetPropertyChangedSignal("Position"):Connect(function() cam_hits = cam_hits + 1 end)
cam8.Position = { X = 1, Y = 0, Z = 0 }
eq("selfcheck7/camera_signal_before_reset", cam_hits, 2)
e8:reset()
cam8.Position = { X = 2, Y = 0, Z = 0 }
eq("selfcheck7/camera_signal_cleared_by_reset", cam_hits, 2)
local ty7 = e.globals.typeof
eq("selfcheck7/typeof_enum_item", ty7(e.Enum.KeyCode.E), "EnumItem")
eq("selfcheck7/typeof_enum_type", ty7(e.Enum.KeyCode), "Enum")
eq("selfcheck7/typeof_plain_table_still_table", ty7({}), "table")
local anc = e.Instance.new("Folder")
local desc = e.Instance.new("Part")
desc.Parent = anc
check("selfcheck7/is_ancestor_of", anc:IsAncestorOf(desc) == true
and desc:IsAncestorOf(anc) == false and anc:IsAncestorOf(anc) == false)
check("selfcheck7/is_ancestor_bad_arg", (raises(function() anc:IsAncestorOf(nil) end)))
local np = e.Instance.new("Folder")
local nchild = e.Instance.new("Part", np)
check("selfcheck7/new_parent_arg", nchild.Parent == np and #np:GetChildren() == 1)
check("selfcheck7/new_parent_bad", (raises(function() e.Instance.new("Part", 5) end)))
check("selfcheck7/new_parent_nil_ok", e.Instance.new("Part", nil).Parent == nil)
end
do
local e = M.new()
local rok, rerr = raises(function() e.getrawmetatable("abc") end)
check("selfcheck8/rawmt_string_rejected", rok
and string.find(rerr, "host shared metatable", 1, true) ~= nil)
local rok2 = raises(function() e.getrawmetatable(setmetatable({}, getmetatable(""))) end)
check("selfcheck8/rawmt_host_mt_table_rejected", rok2)
eq("selfcheck8/rawmt_host_mt_untouched", getmetatable("").__mock_polluted, nil)
eq("selfcheck8/rawmt_plain_table_nil", e.getrawmetatable({}), nil)
local rmt_inst = e.Instance.new("Part")
check("selfcheck8/rawmt_instance_ok", e.getrawmetatable(rmt_inst) == getmetatable(rmt_inst))
local ocalls = 0
local oe = M.new({ on_instance = function() ocalls = ocalls + 1 end })
local other = M.new()
local op = other.Instance.new("Part")
local n0 = #oe.instances
local c0 = ocalls
local ok_cross, err_cross8 = raises(function() oe.Instance.new("Part", op) end)
check("selfcheck8/new_cross_env_rejected", ok_cross
and string.find(err_cross8, "another mock environment", 1, true) ~= nil)
eq("selfcheck8/new_cross_env_no_orphan", #oe.instances, n0)
eq("selfcheck8/new_cross_env_no_callback", ocalls, c0)
local dead = oe.Instance.new("Part")
dead:Destroy()
local n1 = #oe.instances
local c1 = ocalls
local ok_dead, err_dead8 = raises(function() oe.Instance.new("Part", dead) end)
check("selfcheck8/new_destroyed_parent_rejected", ok_dead
and string.find(err_dead8, "destroyed", 1, true) ~= nil)
eq("selfcheck8/new_destroyed_no_orphan", #oe.instances, n1)
eq("selfcheck8/new_destroyed_no_callback", ocalls, c1)
local pfolder = oe.Instance.new("Folder")
local n2 = #oe.instances
local c2 = ocalls
local pchild = oe.Instance.new("Part", pfolder)
check("selfcheck8/new_valid_parent_ok", pchild.Parent == pfolder and #pfolder:GetChildren() == 1
and #oe.instances == n2 + 1 and ocalls == c2 + 1)
local uis = e.game:GetService("UserInputService")
local kcE = e.Enum.KeyCode.E
local began = 0
local began_input
uis.InputBegan:Connect(function(inp) began = began + 1; began_input = inp end)
e:press_key(kcE, true)
eq("selfcheck8/key_enum_press_fires", began, 1)
eq("selfcheck8/key_enum_input_name", began_input.KeyCode, "E")
check("selfcheck8/key_enum_isdown", uis:IsKeyDown(kcE) == true and uis:IsKeyDown("E") == true)
e:press_key(kcE, false)
check("selfcheck8/key_enum_release", uis:IsKeyDown(kcE) == false and uis:IsKeyDown("E") == false)
e:press_key("F", true)
check("selfcheck8/key_string_isdown_enum", uis:IsKeyDown(e.Enum.KeyCode.F) == true)
e:press_key("F", false)
check("selfcheck8/key_bad_arg_rejected",
(raises(function() uis:IsKeyDown({}) end)) and (raises(function() uis:IsKeyDown(5) end)))
check("selfcheck8/key_other_enum_rejected",
(raises(function() e:press_key(e.Enum.UserInputType.MouseButton1, true) end)))
local rs = e.game:GetService("RunService")
local fired = { a = 0, b = 0, c = 0 }
rs:BindToRenderStep("same", 10, function() fired.a = fired.a + 1 end)
rs:BindToRenderStep("same", 20, function() fired.b = fired.b + 1 end)
rs:BindToRenderStep("other", 30, function() fired.c = fired.c + 1 end)
eq("selfcheck8/bind_same_name_once", #rs._bound, 2)
e:advance(1 / 60)
check("selfcheck8/bind_same_name_replaced",
fired.a == 0 and fired.b == 1 and fired.c == 1)
rs:UnbindFromRenderStep("same")
e:advance(1 / 60)
check("selfcheck8/bind_unbind_after_replace", fired.b == 1 and fired.c == 2)
local ss = e.globals.string.split
local parts_inf = ss("a,b,c", ",", math.huge)
check("selfcheck8/split_inf_parts", #parts_inf == 3
and parts_inf[1] == "a" and parts_inf[2] == "b" and parts_inf[3] == "c")
local parts_one = ss("a,b,c", ",", 1)
check("selfcheck8/split_one_parts", #parts_one == 2 and parts_one[2] == "b,c")
check("selfcheck8/split_bad_maxparts",
(raises(function() ss("a,b", ",", -1) end))
and (raises(function() ss("a,b", ",", 1.5) end))
and (raises(function() ss("a,b", ",", 0 / 0) end)))
e:route("mock.local/badstr", function() return { status = "200", body = "x" } end)
e:route("mock.local/badzero", function() return { status = 0, body = "x" } end)
e:route("mock.local/badnan", function() return { status = 0 / 0, body = "x" } end)
e:route("mock.local/good", function() return { status = 201, body = "ok" } end)
local s_ok1, s_e1 = raises(function() e.HttpService:RequestAsync({ Url = "https://mock.local/badstr" }) end)
local s_ok2, s_e2 = raises(function() e.HttpService:RequestAsync({ Url = "https://mock.local/badzero" }) end)
local s_ok3, s_e3 = raises(function() e.HttpService:RequestAsync({ Url = "https://mock.local/badnan" }) end)
check("selfcheck8/status_bad_rejected", s_ok1 and s_ok2 and s_ok3
and string.find(s_e1, "integer 100-599", 1, true) ~= nil
and string.find(s_e2, "integer 100-599", 1, true) ~= nil
and string.find(s_e3, "integer 100-599", 1, true) ~= nil)
local r_good = e.HttpService:RequestAsync({ Url = "https://mock.local/good" })
check("selfcheck8/status_good_ok", r_good.StatusCode == 201 and r_good.Body == "ok"
and r_good.Success == true)
local d8 = e.Instance.new("Part")
local kid8 = e.Instance.new("Part")
kid8.Parent = d8
local dlog = {}
local dcalls, kcalls = 0, 0
local seen_parent_destroyed, seen_kid_destroyed
d8.Destroying:Connect(function()
dcalls = dcalls + 1
seen_parent_destroyed = d8:IsDestroyed()
dlog[#dlog + 1] = "D:Par:" .. tostring(seen_parent_destroyed)
d8:AddTag("during")
d8.Name = "Renamed"
local re = d8:Destroy()
dlog[#dlog + 1] = "re:" .. tostring(re)
end)
kid8.Destroying:Connect(function()
kcalls = kcalls + 1
seen_kid_destroyed = kid8:IsDestroyed()
dlog[#dlog + 1] = "D:Kid:" .. tostring(seen_kid_destroyed)
end)
d8:Destroy()
eq("selfcheck8/destroying_parent_not_destroyed_yet", seen_parent_destroyed, false)
eq("selfcheck8/destroying_kid_not_destroyed_yet", seen_kid_destroyed, false)
eq("selfcheck8/destroying_fired_once", dcalls, 1)
eq("selfcheck8/destroying_kid_fired_once", kcalls, 1)
eq("selfcheck8/destroying_order", table.concat(dlog, ","),
"D:Par:false,re:nil,D:Kid:false")
check("selfcheck8/destroying_changes_applied", d8.Name == "Renamed"
and d8:HasTag("during") and #d8:GetTags() == 1)
check("selfcheck8/destroyed_after_destroying", d8:IsDestroyed() and kid8:IsDestroyed()
and d8.Destroying:Count() == 0)
local ea, eb = M.new(), M.new()
local ty8 = ea.globals.typeof
check("selfcheck8/typeof_cross_env_enum_item", ty8(eb.Enum.KeyCode.E) == "EnumItem")
check("selfcheck8/typeof_cross_env_enum_type", ty8(eb.Enum.KeyCode) == "Enum")
check("selfcheck8/typeof_cross_env_instance", ty8(eb.Instance.new("Part")) == "Instance")
check("selfcheck8/typeof_plain_and_own", ty8({}) == "table" and ty8(ea.Enum.KeyCode.E) == "EnumItem")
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
