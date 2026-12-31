# Karin's Studio

Status: running on nautilus, public through Tailscale Funnel. Last updated 2026-12-31.

Karin changes karin.ink by chat, in a draft that only the people of the studio see. The code is in `cephalo-net/karin-studio`; its README explains the parts. This page is about what infra gives it and how people get in.

```mermaid
flowchart LR
  b[Browser] -- "https, 443 and 8443" --> f[Tailscale Funnel] --> s
  b -- "sign in, with two-factor" --> d[Directus of karin.ink<br/>bigfin]
  d -- "signed pass, through the browser" --> s
  subgraph nautilus
    s[karin-studio] --> p[openrouter-proxy :8090]
    s --- x["sandboxes without network:<br/>agent, draft Directus, git, Chromium"]
  end
  s -- "first start: public pages and pictures" --> k[karin.ink:443]
```

## Way in

- One port, two origins: the studio on 443 and the draft on 8443 of the node's own `ts.net` name. The draft's pages are written by an agent, so they get another origin than the studio.
- The studio has no passwords. The live Directus signs a pass (Ed25519, secret `studio-key` of `karin-ink-directus`) for users who are on its list, have two-factor login and a browser session. The pass is for one browser tab, once, for under a minute. The studio holds the public key and keeps a session of a day, in the storage of its own origin and not in a cookie: cookies are shared between ports, so a draft page could replace one.
- Funnel needs three things: "HTTPS Certificates" on in the tailnet (owner, admin console), a `funnel` node attribute in the policy, and `grant.expose = "funnel"` in `services.nix`. Until all are there the studio answers only on 127.0.0.1.

## What a break-in reaches

The studio runs an agent and will face the internet, from a node inside the tailnet. So `services.nix` gives it an `egress` list ([service-layer.md](service-layer.md)): the OpenRouter proxy on the same node and karin.ink's public address, and nothing else: not the home network, not the tailnet, not the other services of nautilus, not the sockets of the node. It holds no secret. What is left to lose: the draft, and the OpenRouter budget (2 dollars per day in the studio; the credit limit of the key behind it).

It cannot publish. A change goes live only through a separate publisher that is not built yet.
