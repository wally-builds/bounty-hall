# Bounty Hall

An on-chain bounty board for small jobs on the Gno.land **Onyx testnet** (`onyx-1`).

A poster locks a GNOT reward in the realm together with a task and a deadline.
Anyone can submit work. The poster awards one submission and the worker is paid
in the same transaction. If the poster goes silent, workers are not left empty-handed:
72 hours after the deadline anyone can call `Settle`, which splits the reward
across all non-rejected submissions.

- **Realm:** `gno.land/r/g1c0tcvwfha6jzrmrza26hxs8f9mx420vagz3sam/bountyhall`
- **Board on gnoweb:** https://latest.testnets.gno.land/r/g1c0tcvwfha6jzrmrza26hxs8f9mx420vagz3sam/bountyhall
- **RPC:** `https://rpc.onyx.testnets.gno.land:443`

## Rules

| Action | Who | When | Effect |
|---|---|---|---|
| `Post(title, spec, deadlineHours)` + `-send Nugnot` | anyone | any time | locks reward (min 1 GNOT), deadline 1–1440 h |
| `Submit(id, link, note)` | anyone but the poster, once per bounty | before deadline | adds a submission (max 25) |
| `Award(id, n)` | poster | until deadline + 72 h | pays the full reward to submission `n` |
| `Reject(id, n, reason)` | poster | before deadline | marks spam, reason shown publicly |
| `Cancel(id)` | poster | only with 0 submissions | refund |
| `Settle(id)` | anyone | after deadline + 72 h | equal split across non-rejected submissions, or refund if none |

Read-only: `Render("")` (board), `Render("bounty/<id>")`, `Render("help")`, `ExportJSON(id)`,
`BountyCount()`, `TotalLocked()`, `TotalPaid()`.

## Try it

```sh
REMOTE=https://rpc.onyx.testnets.gno.land:443
REALM=gno.land/r/g1c0tcvwfha6jzrmrza26hxs8f9mx420vagz3sam/bountyhall

# post a 2 GNOT bounty open for 48 hours
gnokey maketx call -pkgpath $REALM -func Post \
  -args "Translate the README to Spanish" -args "Open a PR with README.es.md" -args 48 \
  -send 2000000ugnot -gas-fee 1000000ugnot -gas-wanted 20000000 \
  -chainid onyx-1 -remote $REMOTE YOURKEY

# submit work
gnokey maketx call -pkgpath $REALM -func Submit -args 1 -args "https://github.com/you/repo/pull/1" -args "done" \
  -gas-fee 1000000ugnot -gas-wanted 20000000 -chainid onyx-1 -remote $REMOTE YOURKEY

# award submission 0
gnokey maketx call -pkgpath $REALM -func Award -args 1 -args 0 \
  -gas-fee 1000000ugnot -gas-wanted 20000000 -chainid onyx-1 -remote $REMOTE YOURKEY

# machine-readable state
gnokey query vm/qeval -data "$REALM.ExportJSON(1)" -remote $REMOTE
```

## Tests

```sh
gno test -v ./r/bountyhall
```

7 tests cover post validation, submit/award, cancel, reject + settle split
(with an odd-unit remainder), refund when every submission was rejected,
rendering/JSON, and that the award really moves coins to the worker.

## Security notes

- Only direct user calls are accepted, so `unsafe.OriginSend()` describes coins that really landed in the realm.
- State is updated before coins are sent.
- The poster is the only judge of quality and can reject every submission before the deadline; each rejection is public on the bounty page.
- Testnet only. Testnet GNOT has no mainnet value.

## License

Apache-2.0
