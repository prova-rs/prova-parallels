# Contract

This document states what `prova-parallels` guarantees to the projects that depend on it. It is the
package's spec.

Each normative statement carries a `<!-- claim: id -->` anchor. A proof in `proofs/` names the claims
it proves with `covers`. `prova attest` fails on a claim that no passing proof covers, and `prova
specs backfill` fails on a proof that no claim backs.

## What is proven where

The package drives Parallels Desktop's `prlctl`, which runs only on a Mac with Parallels installed.
Most claims are proven hermetically: the proof replaces `shell.run` with a scripted `prlctl` that
records every call and answers as Parallels would, so it proves the commands the package sends, in
order, and what it does with each answer. Those proofs run everywhere, including CI.

One claim, `provisions-a-guest`, needs a real Parallels host and a base VM template named in
`PROVA_PARALLELS_IMAGE`. Its proof skips everywhere else, so CI never attests it. CI attests the
other claims one at a time, by address, and leaves this one to a run on a Parallels host.

## The namespace

<!-- claim: namespace -->
`require("parallels")` returns a table with the `vm` factory.

## Provisioning a VM

<!-- claim: image-required -->
`parallels.vm(ctx, opts)` requires `opts.image`, the base VM template to clone. Without it, `vm`
raises an error that names `image`, before it runs any `prlctl` command.

<!-- claim: linked-clone -->
`vm` makes a linked clone of `opts.image`, so the template is never changed. The clone takes
`opts.name` when it's given, and otherwise a name made of `prova-`, the image name with every
non-alphanumeric character replaced by `-`, and the current time.

<!-- claim: teardown -->
Once the clone exists, `vm` registers its teardown on `ctx` before it starts the VM: the clone is
stopped with `prlctl stop --kill` and then deleted. A start or a boot that fails is cleaned up the
same way.

<!-- claim: ready-when-returned -->
`vm` starts the clone and returns only after `prlctl exec CLONE true` succeeds, retrying until then.
`opts.timeout` bounds the wait, and defaults to 120 seconds.

## Driving the guest

<!-- claim: run -->
`vm:run(argv)` runs `argv` in the guest through `prlctl exec` and returns its standard output. When
the command fails, it raises an error that includes the command's standard error.

<!-- claim: ip -->
`vm:ip()` returns the guest's first IP address, as `hostname -I` lists it.

## On a Parallels host

<!-- claim: provisions-a-guest -->
On a Mac with Parallels Desktop, `vm` provisions a real Linux guest from the template, runs commands
in it, and reports an IP address.
