local unpack_ = table.unpack or unpack
local pack = function(...)
return { n = select("#", ...), ... }
end
local M = {}
local function new_signal()
local sig = { _listeners = {}, _seq = 0 }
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
return true
end
return conn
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
function inst_mt.__index(self, k)
local st = STATE[self]
if st == nil then
return nil
end
if k == "Changed" then
return st.changed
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
local old = st.props[k]
if old == v then
return
end
st.props[k] = v
local function report(errs)
if errs ~= nil then
for i = 1, #errs do
st.env.errors[#st.env.errors + 1] = { stage = "signal", err = errs[i] }
end
end
end
local sig = st.signals[k]
if sig ~= nil then
local _, errs = sig:Fire(v, old)
report(errs)
end
local _, errs = st.changed:Fire(k, v)
report(errs)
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
function inst_methods:IsA(class_name)
if type(class_name) ~= "string" then
error("IsA expects a string", 2)
end
if class_name == "Instance" then
return true
end
return STATE[self].props.ClassName == class_name
end
function inst_methods:Destroy()
STATE[self].destroyed = true
return nil
end
function inst_methods:IsDestroyed()
return STATE[self].destroyed == true
end
function M.new(opts)
if opts ~= nil and type(opts) ~= "table" then
error("opts must be a table", 2)
end
opts = opts or {}
local env = {}
env.requests = {}
env.errors = {}
env.instances = {}
env._routes = {}
env._queue = {}
env._gc = {}
env.on_instance = opts.on_instance
local shared = {}
env.shared = shared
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
HttpGet = function(_, u) return (dispatch("GET", u, nil)) end,
HttpGetAsync = function(_, u) return (dispatch("GET", u, nil)) end,
HttpPost = function(_, u, b) return (dispatch("POST", u, b)) end,
HttpPostAsync = function(_, u, b) return (dispatch("POST", u, b)) end,
}
env.HttpService = {
GetAsync = function(_, u) return (dispatch("GET", u, nil)) end,
PostAsync = function(_, u, b) return (dispatch("POST", u, b)) end,
RequestAsync = function(_, o)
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
end,
}
env.Instance = {}
function env.Instance.new(class_name)
if type(class_name) ~= "string" or class_name == "" then
error("Instance.new expects a non-empty class name", 2)
end
local inst = setmetatable({}, inst_mt)
STATE[inst] = {
props = { ClassName = class_name, Name = class_name, Text = "", Parent = nil },
signals = {},
changed = new_signal(),
destroyed = false,
env = env,
}
env.instances[#env.instances + 1] = inst
if env.on_instance ~= nil then
env.on_instance(inst)
end
return inst
end
local function spawn(fn, ...)
if type(fn) ~= "function" then
error("task.spawn expects a function", 2)
end
env._queue[#env._queue + 1] = { fn = fn, args = pack(...) }
return nil
end
env.task = { spawn = spawn, defer = spawn }
function env:flush(limit)
if limit == nil then
limit = #self._queue
end
if type(limit) ~= "number" or limit < 0 or limit % 1 ~= 0 then
error("flush limit must be a non-negative integer", 2)
end
local ran = 0
while ran < limit and #self._queue > 0 do
local item = table.remove(self._queue, 1)
ran = ran + 1
local ok, err = pcall(item.fn, unpack_(item.args, 1, item.args.n))
if not ok then
self.errors[#self.errors + 1] = { stage = "task", err = err }
end
end
return ran
end
function env:pending()
return #self._queue
end
env.getgenv = function()
return shared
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
env.getgc = function()
local out = {}
for i = 1, #env._gc do
out[i] = env._gc[i]
end
return out
end
function env:reset()
self.requests = {}
self.errors = {}
self.instances = {}
self._queue = {}
self._gc = {}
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
local function guard_bucket(obj)
local b = guard_state[obj]
if b == nil then
b = {}
guard_state[obj] = b
end
return b
end
function guard_impl.is_busy(obj, key)
local b = guard_state[obj]
return b ~= nil and b[key] == true
end
function guard_impl.acquire(obj, key)
if guard_impl.is_busy(obj, key) then
return false
end
guard_bucket(obj)[key] = true
return true
end
function guard_impl.release(obj, key)
local b = guard_state[obj]
if b ~= nil then
b[key] = nil
if next(b) == nil then
guard_state[obj] = nil
end
end
end
function guard_impl.run(obj, key, fn, ...)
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
check("inst/changed_readonly", (raises(function() label.Changed = 1 end)))
check("inst/internal_key_readonly", (raises(function() label._props = {} end)))
check("inst/non_string_key", (raises(function() label[1] = "x" end)))
check("inst/new_bad_type", (raises(function() env.Instance.new(123) end)))
check("inst/new_empty", (raises(function() env.Instance.new("") end)))
eq("inst/not_destroyed", label:IsDestroyed(), false)
label:Destroy()
eq("inst/destroyed", label:IsDestroyed(), true)
local ok_d, err_d = raises(function() label.Text = "nope" end)
check("inst/set_after_destroy", ok_d and string.find(err_d, "destroyed", 1, true) ~= nil, err_d)
local extra = env.Instance.new("TextButton")
eq("inst/button_class", extra.ClassName, "TextButton")
eq("inst/count", #env.instances, 2)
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
local list = env.getgc()
eq("gc/len", #list, 2)
eq("gc/order", list[2].name, "b")
list[1] = nil
eq("gc/copy_isolated", env.getgc()[1].name, "a")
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
env:reset()
eq("reset/requests", #env.requests, 0)
eq("reset/errors", #env.errors, 0)
eq("reset/gc", #env.getgc(), 0)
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
print(string.format("MOCK ENV TEST: pass=%d fail=%d", pass, fail))
return { pass = pass, fail = fail }
end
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
return M
