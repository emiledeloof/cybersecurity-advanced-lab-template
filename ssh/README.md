# SSH access toolkit

Key-based SSH access to the whole lab from the host, through a bastion, with
password authentication disabled. Full explanation, the port-forwarding examples
and a critical security review are in
[`../docs/ssh-access-and-tunneling.md`](../docs/ssh-access-and-tunneling.md).

## Files

| File                    | Purpose                                                             |
|-------------------------|---------------------------------------------------------------------|
| `csa_ed25519.pub`       | the public key authorised on every machine (private key stays on the host) |
| `01-provision-csa.sh`   | run ON a machine (root/sudo): create user `csa`, install the key, passwordless sudo, Alpine account-unlock |
| `02-harden-sshd.sh`     | run ON a machine: disable SSH password authentication (key-only)    |
| `99-unharden-sshd.sh`   | revert: re-enable password auth (needed for the password-based Ansible) |
| `ssh_config.snippet`    | append to the host's `~/.ssh/config`: `ssh csa-web`, `ssh csa-database`, … |

## Set up from scratch (reproduce)

**On the host**, from the repo root: generate the keypair (once)
```bash
ssh-keygen -t ed25519 -f ~/.ssh/csa_ed25519          # update csa_ed25519.pub here if regenerated
cat ssh/ssh_config.snippet >> ~/.ssh/config
```

**On each machine**, as root (scripts copied via scp, or pasted):
```bash
sh 01-provision-csa.sh        # create csa + install key
```

Verify from the host that `ssh csa-<host>` works, **then** on each machine:
```bash
sh 02-harden-sshd.sh          # disable password auth
```

Order matters: always confirm key login works **before** running
`02-harden-sshd.sh` on a host. `02` uses `reload` (not `restart`), so it won't
drop your current session even if something is wrong.

## Recovery / revert

- Two independent key paths exist per host: **`csa`** (primary) and the original
  **`vagrant`** user's per-machine key under `.vagrant/machines/<host>/virtualbox/private_key`
  (kept as a fallback). Password auth being off does not affect either key.
- Re-enable passwords: run `99-unharden-sshd.sh` on the host(s). Do this before
  re-running `ansible/run-on-isprouter.sh`, which logs in with the vagrant
  **password**.
- Remove the client config: delete the `Host csa-*` block from `~/.ssh/config`.

## Reachable names (via the bastions)

`csa-isprouter csa-companyrouter csa-homerouter csa-red` (direct) ·
`csa-dns csa-web csa-database csa-employee` (via companyrouter) ·
`csa-remote-employee` (via homerouter).
