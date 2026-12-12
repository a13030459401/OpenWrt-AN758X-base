# OpenWrt-AN758X-base (Public Airoha AN7581 & AN7583 Base ImageBuilder)

Open-source base ImageBuilder build pipeline for Airoha `an7581` and `an7583` targets based on PonWrt.

- Daily scheduled upstream check at **01:00 CST (UTC 17:00)** via GitHub Actions (`rebuild-base-ib.yml`).
- Automatically skips builds when upstream commits are unchanged; rebuilds and publishes clean standalone ImageBuilder tarballs to Release `base-ib` whenever upstream updates.
