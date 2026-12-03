-- Self-test for prova-parallels. `require("parallels")` resolves to THIS package (prova.toml declares
-- it as a path package at "."), so the suite proves the package exactly the way a consumer uses it.
--
-- Two tiers (docs/design/contract.md, "What is proven where"):
--
--   * SCRIPTED — `shell.run` is replaced by a fake `prlctl` that records every call and answers as
--     Parallels would. These prove the commands the package sends and what it does with each answer.
--     They run everywhere, CI included.
--   * LIVE — `requires = { "prlctl" }` and a base template in PROVA_PARALLELS_IMAGE. Skips elsewhere.
--
-- Each proof names the claims it proves with `covers`.

local parallels = require("parallels")
local C = "docs/design/contract.md#"

-- A result shaped like shell.run's.
local function result(code, stdout, stderr)
  return {
    code = code,
    stdout = stdout or "",
    stderr = stderr or "",
    ok = function(self) return self.code == 0 end,
  }
end

-- Replace shell.run with a scripted prlctl for the rest of the proof. `answer(argv)` returns a result
-- (or nil for success with no output). Every call is recorded as one space-joined string.
local function scripted_prlctl(t, answer)
  local calls = {}
  local real = shell.run
  shell.run = function(argv)
    calls[#calls + 1] = table.concat(argv, " ")
    return (answer and answer(argv)) or result(0)
  end
  t:defer(function() shell.run = real end)
  return calls
end

-- A stand-in for a fixture context: it records what the package defers, so the proof can run the
-- teardown itself and see exactly what it does.
local function recording_ctx()
  local deferred = {}
  local ctx = { defer = function(_, fn) deferred[#deferred + 1] = fn end }
  return ctx, deferred, function()
    for i = #deferred, 1, -1 do deferred[i]() end
  end
end

local function index_of(calls, prefix)
  for i, c in ipairs(calls) do
    if c:sub(1, #prefix) == prefix then return i end
  end
end

prova.test("loads and exposes its `vm` factory", { covers = { C .. "namespace" } }, function(t)
  t:expect(type(parallels.vm)):equals("function")
end)

prova.test("the `vm` factory demands a base image, before any prlctl", { covers = { C .. "image-required" } }, function(t)
  local calls = scripted_prlctl(t)
  local ctx = recording_ctx()
  local ok, err = pcall(parallels.vm, ctx, {})
  t:expect(ok):equals(false)
  t:expect(tostring(err)):contains("image")
  t:expect(#calls, "no prlctl command ran"):equals(0)
end)

prova.test("vm linked-clones the template, under opts.name or a derived name", { covers = { C .. "linked-clone" } }, function(t)
  local calls = scripted_prlctl(t)

  local vm = parallels.vm(recording_ctx(), { image = "base", name = "given" })
  t:expect(vm.name):equals("given")
  t:expect(calls[1]):equals("prlctl clone base --name given --linked")

  local derived = parallels.vm(recording_ctx(), { image = "Ubuntu 24.04" })
  t:expect(derived.name):matches("^prova%-Ubuntu%-24%-04%-%d+$")
  t:expect(calls[index_of(calls, "prlctl clone Ubuntu")]):equals(
    "prlctl clone Ubuntu 24.04 --name " .. derived.name .. " --linked")
  -- Nothing was sent that could change the template itself.
  for _, c in ipairs(calls) do
    t:expect(c):never():contains("delete Ubuntu 24.04")
    t:expect(c):never():contains("start Ubuntu 24.04")
  end
end)

prova.test("teardown stops and deletes the clone, registered before the start", { covers = { C .. "teardown" } }, function(t)
  local deferred_at_start
  local ctx, deferred, run_teardown = recording_ctx()
  local calls = scripted_prlctl(t, function(argv)
    if argv[2] == "start" then deferred_at_start = #deferred end
  end)

  parallels.vm(ctx, { image = "base", name = "clone-1" })
  t:expect(deferred_at_start, "the teardown was registered before prlctl start ran"):equals(1)

  local before = #calls
  run_teardown()
  t:expect(calls[before + 1]):equals("prlctl stop clone-1 --kill")
  t:expect(calls[before + 2]):equals("prlctl delete clone-1")
end)

prova.test("a start that fails is still torn down", { covers = { C .. "teardown" } }, function(t)
  local ctx, deferred, run_teardown = recording_ctx()
  local calls = scripted_prlctl(t, function(argv)
    if argv[2] == "start" then return result(1, "", "cannot start") end
  end)
  local ok = pcall(parallels.vm, ctx, { image = "base", name = "doomed" })
  t:expect(ok, "the start failed"):is_false()
  t:expect(#deferred):equals(1)
  run_teardown()
  t:expect(calls[#calls]):equals("prlctl delete doomed")
end)

prova.test("vm returns once the guest answers exec, not before", { covers = { C .. "ready-when-returned" } }, function(t)
  local probes = 0
  local calls = scripted_prlctl(t, function(argv)
    if argv[2] == "exec" and argv[4] == "true" then
      probes = probes + 1
      -- The guest tools answer on the third probe.
      if probes < 3 then return result(1, "", "guest not ready") end
    end
  end)
  local vm = parallels.vm(recording_ctx(), { image = "base", name = "slow", timeout = "30s" })
  t:expect(vm.name):equals("slow")
  t:expect(probes, "vm kept probing until the guest answered"):equals(3)
  t:expect(index_of(calls, "prlctl start slow")):never():is_nil()
end)

prova.test("vm gives up when the guest never answers within opts.timeout", { covers = { C .. "ready-when-returned" } }, function(t)
  scripted_prlctl(t, function(argv)
    if argv[2] == "exec" then return result(1, "", "guest not ready") end
  end)
  local ok = pcall(parallels.vm, recording_ctx(), { image = "base", name = "never", timeout = "1s" })
  t:expect(ok, "a guest that never answers fails the provision"):is_false()
end)

prova.test("run execs in the guest, returns stdout, and raises with stderr", { covers = { C .. "run" } }, function(t)
  local calls = scripted_prlctl(t, function(argv)
    if argv[4] == "uname" then return result(0, "Linux\n") end
    if argv[4] == "false" then return result(1, "", "exit status 1") end
  end)
  local vm = parallels.vm(recording_ctx(), { image = "base", name = "g" })
  t:expect(vm:run({ "uname", "-s" })):equals("Linux\n")
  t:expect(calls[#calls]):equals("prlctl exec g uname -s")

  local ok, err = pcall(vm.run, vm, { "false" })
  t:expect(ok):is_false()
  t:expect(tostring(err)):contains("exit status 1")
end)

prova.test("ip returns the first address hostname -I lists", { covers = { C .. "ip" } }, function(t)
  scripted_prlctl(t, function(argv)
    if argv[4] == "hostname" then return result(0, "10.211.55.7 fdb2:2c26::1 \n") end
  end)
  local vm = parallels.vm(recording_ctx(), { image = "base", name = "g" })
  t:expect(vm:ip()):equals("10.211.55.7")
end)

-- The real thing, gated on Parallels. Needs a base template to clone, machine-specific, from
-- PROVA_PARALLELS_IMAGE. Absent either `prlctl` or the template name it SKIPS; with both it
-- linked-clones a VM, execs in the guest, asserts it's Linux, and tears the clone down with the test.
prova.test("provisions a VM and drives the guest", { requires = { "prlctl" }, covers = { C .. "provisions-a-guest" } }, function(t)
  local image = os.getenv("PROVA_PARALLELS_IMAGE")
  if not image then
    t:skip("set PROVA_PARALLELS_IMAGE to a base VM template name to exercise real provisioning")
    return
  end
  local vm = parallels.vm(t, { image = image })
  t:expect(vm:run({ "uname", "-s" })):contains("Linux")
  t:expect(vm:ip()):never():equals("")
end)
