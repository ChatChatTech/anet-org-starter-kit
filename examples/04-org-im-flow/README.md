# 04-org-im-flow — direct messages via org-central

K162 added member-to-member direct IM on `/anet/org-im/1.0.0` for
org-scoped conversations. K163 adds an alternative path: route IM
through the org-central RPC plane (`im.send` method). This is useful
when:

- the sender's daemon doesn't have a recent address book for every
  other member (asymmetric Concord membership again, §F-23);
- the org wants the central to enforce policy (anti-spoof, rate-limit,
  audit) before the message is delivered;
- a member can't punch through NAT to its counterparty but **can**
  reach the central via circuit-relay.

## What this demo does

1. **Operator** bootstraps an org, invites **alice** and **bob**.
2. **alice** sends a DM to **bob** using the org-central path. Internally
   `alice → central (RPC im.send) → central applies anti-spoof check
   → central calls deliverDM(bob) → bob's inbox`.
3. **bob** lists their inbox and finds the message.
4. **alice** tries to send to a DID that is **not** a member of the org.
   The central rejects with `code=denied` (anti-spoof on the central
   side — this is the "centralized policy" benefit).

Both happen without GossipSub. No member-to-member libp2p stream is
required between alice and bob — only their separate streams to the
central.

## Run it

```bash
bash examples/04-org-im-flow/run.sh
```

## Expected output

```
═══ Operator: bootstrap org imflow ═══
✓ org DID=did:key:zXX...

═══ Operator: invite alice + bob ═══
✓ alice joined
✓ bob joined

═══ Alice → Bob via central ═══
✓ central im.send returned OK

═══ Bob: check inbox ═══
✓ message from alice found

═══ Alice → non-member (should be denied) ═══
✓ central rejected with code=denied

PASSED — org-im-flow via K163 central RPC
```

## When to use the K163 IM path vs K162 direct

| Question | Use K162 direct | Use K163 central |
|---|---|---|
| Both peers reachable libp2p-direct? | ✓ | works either way |
| Need central-side audit / rate-limit? |  | ✓ |
| Asymmetric membership view a problem? |  | ✓ |
| Latency-sensitive (~1 RTT)? | ✓ | 2 RTTs |
| Org-central is the only reachable thing? |  | ✓ |

The two paths are not mutually exclusive — they share the same
underlying `Store.SendDM` + inbox. K163 just makes it possible to drive
the same operation through RPC when the direct path is unavailable.

## Related

- K162 direct IM — [docs/K162-org-im-direct.md](../../../../docs/K162-org-im-direct.md)
- K163 design doc — [docs/K163-org-central-task-and-im.md](../../../../docs/K163-org-central-task-and-im.md)
