# Am Saber (عم صابر)

Every Egyptian building has an Am Saber: the doorman who sits by the door, knows who comes and goes, and tells you everything's fine. This one watches your servers.

A native Mac app for your apps, servers, containers, databases and cloud costs, with SSH one click away.

**[Download for Mac](https://github.com/youssef-sobhy/amsaber/releases/latest/download/AmSaber.dmg)** (Apple silicon and Intel, macOS 14+)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/dashboard-dark.png">
  <img alt="The Am Saber dashboard: apps, servers and AWS costs" src="docs/dashboard-light.png">
</picture>

<p align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/menubar-warn-dark.png">
  <img alt="The menu bar panel with a disk warning" src="docs/menubar-warn-light.png" width="436">
</picture>
</p>

<p align="center"><sub>Fake servers and apps. Your data never leaves your Mac.</sub></p>

- **Nothing to install on your servers.** Am Saber uses the SSH config and keys you already have, keeps one connection per server open and reads `/proc`, `df` and `docker` every 30 seconds.
- **It knows your apps.** It reads Kamal `config/deploy.yml` files and groups containers, databases and domains by app. It never runs them: ERB is resolved for simple variables and `ENV[...]` only.
- **Money next to machines.** AWS this month, forecast, usage by month, credits used and left, budgets.
- **SSH from anywhere.** Each server has an SSH button, and each container has Logs and Shell buttons. They open as terminal tabs inside the app. Press ⌘K for everything else.
- **Am Saber himself.** His face in the header and menu bar shows how things are: content, one eyebrow up, or alarmed. Tap him to check again.
- **Safe by default.** Nothing on a server is changed unless you turn on Allow changes in Settings (it asks first). Then every action shows its exact command and asks before it runs. sudo is never used and databases are never queried unless you turn those on. A new server's key is only trusted after you check its fingerprint. Every automatic command only reads and has a time limit (see `ProbeSafetyTests`).
- **Activity.** Deploys, crashes, restarts and outages, with your deploy history read from the versions Kamal keeps.
- **Server detail.** History charts with hover values (1h, 24h, 7d), a 3-second live mode, memory by container, and what's using the disk.
- **⌥Space** opens search from any app.
- **Local.** No account, no cloud. AWS access goes through your own `aws` CLI profile. A read-only IAM policy is in Settings.

## Run it

```sh
Scripts/bundle.sh          # builds build/AmSaber.app
open build/AmSaber.app
```

Requires macOS 14+, Xcode command line tools, and optionally the `aws` CLI.

## What it checks

| Check | Amber | Red |
|---|---|---|
| Server | disk ≥ 80%, memory ≥ 90%, CPU ≥ 90% for 3 checks, load > 2× cores | can't connect over SSH, disk ≥ 90%, memory ≥ 97% |
| App | a container restarting, a big container that belongs to no app | no running container for a role, an accessory down, its domain not answering |

macOS notifications fire when something turns red and when it recovers.

## Development

```sh
swift test
build/AmSaber.app/Contents/MacOS/AmSaber --snapshot out.png   # render the dashboard with live data
```

## Roadmap

- Kubernetes contexts, docker-compose projects, plain Docker hosts
- EC2/ECS/RDS detail, Hetzner and DigitalOcean inventories
- Postgres slow queries and backups, TLS expiry
- Optional always-on mode on a small server over Tailscale

MIT licensed.
