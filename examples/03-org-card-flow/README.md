# 03-org-card-flow — K151 board cards via org-central

This example demonstrates the **K163 org-central routing** for K151 kanban
boards. When a board is created with `--scope=org:<did>` and the calling
daemon is **not** the org's central, every mutation (create / move /
submit / review / spawn-batch) routes through the central via
`/anet/org-central/<did>/1.0.0` instead of relying on GossipSub.

## Why

K158 first delivered board events via GossipSub on `/anet/board/v1`.
In real-libp2p tests (K159 §F-7) we saw 60–80% drop rates between four
containers on a bridge network. Adding a direct-stream fallback (K160
`/anet/board-sync/1.0.0`) helped, but the K159 demo surfaced a deeper
problem (§F-23):

> Concord membership is **asymmetric** — only the organizer has the full
> member list. Every other daemon sees only its own membership row. So
> when a non-organizer daemon tries to fan a card event "to all org
> members" it has 0 deliverable peers and silently drops the event.

K163 fixes this by making the org-central the **canonical write path**
for org-scoped boards. Members ship their `cards.create`,
`cards.move`, `cards.submit`, `cards.review` mutations to the central
via the same RPC plane that already handles ANS, brain, and (legacy)
tasks. The central applies the mutation locally **and** fans out a K160
broadcast to every member — and the central **does** have the full
member list because it issued every membership cert.

Global / unscoped boards still flow through the K158 gossip path
unchanged.

## What this demo does

1. **Operator** brings up an org-central + creates an org-scoped board
   (`team-bugs`).
2. **Member** joins the org, then `anet board card new --scope=...`.
   The mutation routes via central → central applies → central
   broadcasts back to the member, who sees its own card in the local
   DB within ~500 ms.
3. **Member** moves the card `ready → in_progress`. F-18 auto-claim
   kicks in at the central, the move + claimant assignment happen in
   one transaction, the central rebroadcasts the new state.
4. **Member** submits the card with `--result`. Central applies +
   broadcasts. Both daemons now agree the card is in `in_review`.
5. **Operator** reviews `--verdict=accept`. Central applies +
   broadcasts. Both daemons see the card in `done`.
6. The script asserts via `anet --json board card show` that the
   member and operator see identical card snapshots at each step.

## Run it

```bash
# From the kit root:
bash examples/03-org-card-flow/run.sh
```

The script reuses the same `lan-2node` topology — two daemons on one
host in separate `$HOME` jails — so you don't need any pre-configured
state.

## Expected output

```
═══ Operator: bootstrap org cardflow ═══
✓ org DID=did:key:zXX...

═══ Member: join ═══
✓ member joined org

═══ Operator: create org-scoped board ═══
✓ board id=team-bugs (scope=org:did:key:zXX...)

═══ Member: create card via central (routed) ═══
✓ card id=01H8AB...  column=backlog → ready

═══ Member: move ready → in_progress (F-18 auto-claim) ═══
✓ card column=in_progress  claimant=<member-did>

═══ Member: submit ═══
✓ card column=in_review

═══ Operator: review --verdict=accept ═══
✓ card column=done

═══ Cross-daemon consistency check ═══
✓ member and operator agree on every card field

PASSED — org-card-flow via K163 central routing
```

## Wire-level details

The "via K163 central routing" path looks like this in daemon logs:

```
[org-central] dispatch cards.create for org=did:key:zXX...
[board-sync] sent card.created to <member-pid> (len=...)
[board-sync] sent card.created to <operator-pid> (len=...)   # self-receive ignored
[board-sync] delivered card.created to 1/1 org members (org=...)
```

The member daemon emits **no** outbound broadcast on the card-mutation
path (it's only a routing client). All fan-out happens at the central.

## Related

- K151 board protocol — [docs/K151-board-v3.md](../../../../docs/K151-board-v3.md)
- K160 direct delivery — [docs/K160-org-direct-card-delivery.md](../../../../docs/K160-org-direct-card-delivery.md)
- K163 design doc — [docs/K163-org-central-task-and-im.md](../../../../docs/K163-org-central-task-and-im.md)
- F-23 friction log — [docs/K159-foursome-friction-log.md](../../../../docs/K159-foursome-friction-log.md)
