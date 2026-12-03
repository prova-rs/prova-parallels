# prova-parallels

A package for [Prova](https://github.com/prova-rs/prova) — provision a Parallels VM as a **topology**,
to black-box test a full-OS target Docker can't contain: a systemd unit, a kernel module, a whole
install, a Windows box.

In Prova a **package** is one `prova.toml`-rooted unit that exports a namespace and runs its own
proofs. The factory lives in `init.lua`, its proofs in `proofs/`. It drives `prlctl` through `shell.run` (zero native code) and is
gated on `prlctl`, so it skips cleanly off a Parallels host.

## Use it

Declare it in your project's `prova.toml` (prova 0.30 or later), pinned to a released tag, and register the topology it
advertises — passing the base template to clone via `options`:

```toml
[dependencies]
parallels = "prova-rs/prova-parallels@v1"

[topologies]
vm = { package = "parallels", topology = "vm", options = { image = "ubuntu-24.04" } }
```

Then `prova up vm` stands up a VM (and skips cleanly where `prlctl` isn't on PATH). In a test, use the
factory directly behind `requires = { "prlctl" }`:

```lua
local parallels = require("parallels")

prova.test("the guest is Linux", { requires = { "prlctl" } }, function(t)
  local vm = parallels.vm(t, { image = "ubuntu-24.04" })  -- linked-clone, started, torn down with the test
  t:expect(vm:run({ "uname", "-s" })):contains("Linux")
end)
```

## API

`parallels.vm(ctx, { image, name?, timeout? })` → a handle `{ name, run(argv), ip() }`:

- linked-clones `image` (a template in your Parallels library), starts it, waits for the guest;
- `vm:run(argv)` execs in the guest as root and returns stdout;
- `vm:ip()` is the guest's host-reachable IPv4;
- the clone is stopped and deleted on teardown — the base template is never touched.

## Requirements

Parallels Desktop (`prlctl` on PATH) and a base VM template to clone. Gate anything that provisions
with `requires = { "prlctl" }` so it skips where Parallels is absent. The real-provisioning self-test
also reads `PROVA_PARALLELS_IMAGE` (a template name) and skips without it.

## Design

The package's contract lives in [`docs/design/contract.md`](docs/design/contract.md), declared as
Prova's spec source in `prova.toml`. Each normative statement there carries a `<!-- claim: id -->`
anchor, and each proof in `proofs/` names the claims it proves with `covers`.

Most claims are proven everywhere, CI included, against a scripted `prlctl` that records each call
and answers as Parallels would. That proves the commands the package sends and how it handles each
answer, but not that real Parallels behaves as scripted. One claim, `provisions-a-guest`, needs a
Parallels host and a template in `PROVA_PARALLELS_IMAGE`, and CI can't run it. So CI checks each of
the other claims by address with `prova attest <claim>`, and `prova attest` with no address passes
only on a Parallels host.

## Develop

```bash
prova                        # run proofs/ (the VM proof skips without prlctl and a template)
prova package lint init.lua  # check the namespacing grammar
prova attest                 # every claim proven; passes only on a Parallels host
prova specs backfill         # every proof backed by a claim
```

When you change the API, update the contract first, then the proof that covers the claim, then the
code.

The **Test** workflow runs the self-test on every push; the **Release** workflow (dispatched
manually) tags the next version so consumers can pin `prova-rs/prova-parallels@vX.Y.Z`.

MIT licensed.
