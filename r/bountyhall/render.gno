package bountyhall

import (
	"strconv"
	"strings"
	"time"
)

const realmPath = "gno.land/r/g1c0tcvwfha6jzrmrza26hxs8f9mx420vagz3sam/bountyhall"

func shortAddr(a address) string {
	s := a.String()
	if len(s) <= 14 {
		return s
	}
	return s[:8] + "…" + s[len(s)-4:]
}

func left(t time.Time) string {
	d := time.Until(t)
	if d <= 0 {
		return "passed"
	}
	h := int(d.Hours())
	if h >= 48 {
		return strconv.Itoa(h/24) + "d left"
	}
	if h >= 1 {
		return strconv.Itoa(h) + "h left"
	}
	return strconv.Itoa(int(d.Minutes())) + "m left"
}

// Render shows the board ("" path), a single bounty ("bounty/<id>"),
// or the how-to page ("help").
func Render(path string) string {
	switch {
	case path == "":
		return renderHome()
	case path == "help":
		return renderHelp()
	case strings.HasPrefix(path, "bounty/"):
		id, err := strconv.Atoi(strings.TrimPrefix(path, "bounty/"))
		if err != nil || id < 1 || id > len(bounties) {
			return "# Not found\n\nNo bounty with that id. [Back to the board](:)"
		}
		return renderBounty(bounties[id-1])
	}
	return "# Not found\n\n[Back to the board](:)"
}

func renderHome() string {
	var sb strings.Builder
	sb.WriteString("# Bounty Hall\n\n")
	sb.WriteString("Small jobs paid in GNOT. The reward is locked in this realm when the bounty is posted; the worker is paid in the same transaction as the award. [How it works](:help)\n\n")
	open := 0
	for _, b := range bounties {
		if b.Status == StatusOpen {
			open++
		}
	}
	sb.WriteString("**" + strconv.Itoa(len(bounties)) + "** bounties · **" + strconv.Itoa(open) + "** open · locked " + gnot(totalLocked) + " · paid out " + gnot(totalPaid) + "\n\n")
	if len(bounties) == 0 {
		sb.WriteString("_No bounties yet._\n")
		return sb.String()
	}
	sb.WriteString("| # | Bounty | Reward | Status | Deadline | Subs |\n|---|---|---|---|---|---|\n")
	for i := len(bounties) - 1; i >= 0 && i >= len(bounties)-50; i-- {
		b := bounties[i]
		dl := left(b.Deadline)
		if b.Status != StatusOpen {
			dl = "-"
		}
		sb.WriteString("| " + strconv.Itoa(b.ID) + " | [" + b.Title + "](:bounty/" + strconv.Itoa(b.ID) + ") | " + gnot(b.Reward) + " | " + b.Status + " | " + dl + " | " + strconv.Itoa(len(b.Subs)) + " |\n")
	}
	return sb.String()
}

func renderBounty(b *Bounty) string {
	var sb strings.Builder
	id := strconv.Itoa(b.ID)
	sb.WriteString("# #" + id + " " + b.Title + "\n\n")
	sb.WriteString("- **Reward:** " + gnot(b.Reward) + "\n")
	sb.WriteString("- **Status:** " + b.Status + "\n")
	sb.WriteString("- **Poster:** `" + b.Poster.String() + "`\n")
	sb.WriteString("- **Submit by:** " + b.Deadline.UTC().Format("2006-01-02 15:04 UTC") + " (" + left(b.Deadline) + ")\n")
	sb.WriteString("- **Review window ends:** " + b.reviewEnds().UTC().Format("2006-01-02 15:04 UTC") + " — after this anyone can call `Settle`\n\n")
	sb.WriteString("## Task\n\n" + b.Spec + "\n\n")
	sb.WriteString("## Submissions (" + strconv.Itoa(len(b.Subs)) + "/" + strconv.Itoa(MaxSubmissions) + ")\n\n")
	if len(b.Subs) == 0 {
		sb.WriteString("_None yet._\n\n")
	} else {
		sb.WriteString("| n | Worker | Work | Note | State |\n|---|---|---|---|---|\n")
		for i, s := range b.Subs {
			state := "pending"
			if s.Rejected {
				state = "rejected: " + s.Reason
			}
			if b.Winner == i {
				state = "**awarded**"
			}
			if b.Status == StatusSplit && !s.Rejected {
				state = "paid (split)"
			}
			sb.WriteString("| " + strconv.Itoa(i) + " | `" + shortAddr(s.Worker) + "` | " + s.Link + " | " + s.Note + " | " + state + " |\n")
		}
		sb.WriteString("\n")
	}
	if b.Status == StatusOpen {
		sb.WriteString("## Take part\n\n```\n")
		sb.WriteString("gnokey maketx call -pkgpath " + realmPath + " -func Submit -args " + id + " -args \"https://link-to-your-work\" -args \"short note\" \\\n  -gas-fee 1000000ugnot -gas-wanted 10000000 -chainid onyx-1 -remote https://rpc.onyx.testnets.gno.land:443 YOURKEY\n```\n")
	}
	sb.WriteString("\n[Back to the board](:)\n")
	return sb.String()
}

func renderHelp() string {
	return `# How Bounty Hall works

1. **Post** — lock a reward (min 1 GNOT) with a title, a task and a deadline in hours.
2. **Submit** — anyone except the poster submits one link + note before the deadline.
3. **Award** — the poster picks one submission; the full reward is sent to that worker in the same transaction.
4. **Reject** — before the deadline the poster can reject spam with a public reason.
5. **Cancel** — the poster gets a refund only while nobody has submitted.
6. **Settle** — if the poster stays silent until 72h after the deadline, anyone can settle: the reward is split equally across non-rejected submitters, or refunded to the poster if there are none.

**Limits:** the poster alone judges quality; every rejection is public. This is testnet GNOT and has no mainnet value.

Machine-readable: call ` + "`ExportJSON(id)`" + ` with ` + "`gnokey query vm/qeval`" + `.

[Back to the board](:)
`
}
