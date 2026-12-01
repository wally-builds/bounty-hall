// Realm bountyhall is an on-chain bounty board for small jobs on Gno.land.
//
// A poster locks GNOT in the realm with a task description and a deadline.
// Anyone can submit work (a link plus a short note). Before the deadline
// the poster can award one submission, which pays the worker in the same
// transaction, or reject submissions that are spam.
//
// Workers are protected against a poster who never answers: once the
// deadline plus a review window has passed without an award, anyone can
// call Settle, which splits the reward equally across all non-rejected
// submitters. If there are none, the reward goes back to the poster.
// A poster can cancel and get a refund only while there are no
// submissions at all.
//
// Limits, stated plainly: the poster is the only judge of quality, and a
// poster can reject every submission before the deadline and then reclaim
// the reward via Settle. Rejections are public on the bounty page, so a
// poster's history is visible to the next worker. Testnet only.
package bountyhall

import (
	"chain"
	"chain/banker"
	"chain/runtime/unsafe"
	"strconv"
	"strings"
	"time"
)

const (
	Denom           = "ugnot"
	MinReward       = int64(1000000) // 1 GNOT
	MaxSubmissions  = 25
	MaxTitleLen     = 80
	MaxSpecLen      = 1200
	MaxLinkLen      = 200
	MaxNoteLen      = 280
	MinDeadlineHrs  = 1
	MaxDeadlineHrs  = 24 * 60
	ReviewWindowHrs = 72
)

const (
	StatusOpen      = "open"
	StatusAwarded   = "awarded"
	StatusCancelled = "cancelled"
	StatusSplit     = "settled-split"
	StatusRefunded  = "settled-refund"
)

type Submission struct {
	Worker   address
	Link     string
	Note     string
	At       time.Time
	Rejected bool
	Reason   string
}

type Bounty struct {
	ID       int
	Poster   address
	Title    string
	Spec     string
	Reward   int64
	Created  time.Time
	Deadline time.Time
	Status   string
	Subs     []*Submission
	Winner   int // index into Subs, -1 if none
	PaidOut  int64
	ClosedAt time.Time
}

var (
	bounties    []*Bounty
	totalLocked int64
	totalPaid   int64
	totalRefund int64
)

// --- helpers ---------------------------------------------------------------

func require(ok bool, msg string) {
	if !ok {
		panic("bountyhall: " + msg)
	}
}

func userCaller(cur realm) address {
	prev := cur.Previous()
	require(prev.IsUserCall(), "only direct user calls (gnokey maketx call) are accepted")
	return prev.Address()
}

func mustBounty(id int) *Bounty {
	require(id >= 1 && id <= len(bounties), "unknown bounty id "+strconv.Itoa(id))
	return bounties[id-1]
}

func cleanText(s string, max int, field string) string {
	s = strings.TrimSpace(s)
	require(s != "", field+" must not be empty")
	require(len(s) <= max, field+" is too long (max "+strconv.Itoa(max)+" bytes)")
	// keep the markdown board readable: no table pipes or newlines in one-liners
	return s
}

func oneLine(s string) string {
	s = strings.ReplaceAll(s, "\n", " ")
	s = strings.ReplaceAll(s, "\r", " ")
	return strings.ReplaceAll(s, "|", "/")
}

func pay(cur realm, to address, amount int64) {
	if amount <= 0 {
		return
	}
	bk := banker.NewBanker(banker.BankerTypeRealmSend, cur)
	bk.SendCoins(cur.Address(), to, chain.Coins{chain.NewCoin(Denom, amount)})
}

func (b *Bounty) reviewEnds() time.Time {
	return b.Deadline.Add(time.Duration(ReviewWindowHrs) * time.Hour)
}

func (b *Bounty) liveSubs() []int {
	idx := []int{}
	for i, s := range b.Subs {
		if !s.Rejected {
			idx = append(idx, i)
		}
	}
	return idx
}

func (b *Bounty) close(status string) {
	b.Status = status
	b.ClosedAt = time.Now()
	totalLocked -= b.Reward
}

// --- actions ---------------------------------------------------------------

// Post opens a bounty. Attach the reward with -send, e.g. -send 5000000ugnot.
// deadlineHours is how long workers have to submit (1..1440).
func Post(cur realm, title, spec string, deadlineHours int) int {
	poster := userCaller(cur)
	sent := unsafe.OriginSend()
	require(len(sent) == 1 && sent[0].Denom == Denom, "attach the reward in ugnot only, e.g. -send 5000000ugnot")
	reward := sent[0].Amount
	require(reward >= MinReward, "minimum reward is 1 GNOT (1000000ugnot)")
	require(deadlineHours >= MinDeadlineHrs && deadlineHours <= MaxDeadlineHrs, "deadlineHours must be between 1 and 1440")
	title = oneLine(cleanText(title, MaxTitleLen, "title"))
	spec = cleanText(spec, MaxSpecLen, "spec")

	now := time.Now()
	b := &Bounty{
		ID:       len(bounties) + 1,
		Poster:   poster,
		Title:    title,
		Spec:     spec,
		Reward:   reward,
		Created:  now,
		Deadline: now.Add(time.Duration(deadlineHours) * time.Hour),
		Status:   StatusOpen,
		Winner:   -1,
	}
	bounties = append(bounties, b)
	totalLocked += reward
	return b.ID
}

// Submit adds a piece of work to an open bounty before its deadline.
// One submission per address per bounty; the poster cannot submit.
func Submit(cur realm, id int, link, note string) int {
	worker := userCaller(cur)
	b := mustBounty(id)
	require(b.Status == StatusOpen, "bounty is not open")
	require(time.Now().Before(b.Deadline), "the submission deadline has passed")
	require(worker != b.Poster, "the poster cannot submit to their own bounty")
	require(len(b.Subs) < MaxSubmissions, "this bounty already has the maximum number of submissions")
	for _, s := range b.Subs {
		require(s.Worker != worker, "you already submitted to this bounty")
	}
	link = oneLine(cleanText(link, MaxLinkLen, "link"))
	note = oneLine(strings.TrimSpace(note))
	require(len(note) <= MaxNoteLen, "note is too long (max 280 bytes)")
	b.Subs = append(b.Subs, &Submission{Worker: worker, Link: link, Note: note, At: time.Now()})
	return len(b.Subs) - 1
}

// Award pays the full reward to submission number sub (0-based).
// Only the poster, and only before the review window ends.
func Award(cur realm, id int, sub int) string {
	caller := userCaller(cur)
	b := mustBounty(id)
	require(caller == b.Poster, "only the poster can award")
	require(b.Status == StatusOpen, "bounty is not open")
	require(time.Now().Before(b.reviewEnds()), "the review window has ended; call Settle")
	require(sub >= 0 && sub < len(b.Subs), "unknown submission number")
	s := b.Subs[sub]
	require(!s.Rejected, "that submission was rejected")
	b.Winner = sub
	b.PaidOut = b.Reward
	b.close(StatusAwarded)
	totalPaid += b.Reward
	pay(cur, s.Worker, b.Reward)
	return "paid " + strconv.FormatInt(b.Reward, 10) + Denom + " to " + s.Worker.String()
}

// Reject marks a submission as rejected with a public reason.
// Only the poster, and only before the deadline (so workers see it in time).
func Reject(cur realm, id int, sub int, reason string) {
	caller := userCaller(cur)
	b := mustBounty(id)
	require(caller == b.Poster, "only the poster can reject")
	require(b.Status == StatusOpen, "bounty is not open")
	require(time.Now().Before(b.Deadline), "rejections are only allowed before the deadline")
	require(sub >= 0 && sub < len(b.Subs), "unknown submission number")
	reason = oneLine(cleanText(reason, MaxNoteLen, "reason"))
	b.Subs[sub].Rejected = true
	b.Subs[sub].Reason = reason
}

// Cancel refunds the poster. Only allowed while nobody has submitted.
func Cancel(cur realm, id int) {
	caller := userCaller(cur)
	b := mustBounty(id)
	require(caller == b.Poster, "only the poster can cancel")
	require(b.Status == StatusOpen, "bounty is not open")
	require(len(b.Subs) == 0, "cannot cancel after work was submitted")
	b.close(StatusCancelled)
	totalRefund += b.Reward
	pay(cur, b.Poster, b.Reward)
}

// Settle can be called by anyone after the review window. It splits the
// reward equally across non-rejected submitters (remainder to the first),
// or refunds the poster if there are none.
func Settle(cur realm, id int) string {
	userCaller(cur)
	b := mustBounty(id)
	require(b.Status == StatusOpen, "bounty is not open")
	require(!time.Now().Before(b.reviewEnds()), "the review window has not ended yet")
	live := b.liveSubs()
	if len(live) == 0 {
		b.close(StatusRefunded)
		totalRefund += b.Reward
		pay(cur, b.Poster, b.Reward)
		return "no valid submissions; refunded the poster"
	}
	share := b.Reward / int64(len(live))
	rest := b.Reward - share*int64(len(live))
	b.PaidOut = b.Reward
	b.close(StatusSplit)
	totalPaid += b.Reward
	for n, i := range live {
		amt := share
		if n == 0 {
			amt += rest
		}
		pay(cur, b.Subs[i].Worker, amt)
	}
	return "split " + strconv.FormatInt(b.Reward, 10) + Denom + " across " + strconv.Itoa(len(live)) + " submitters"
}

// --- read-only -------------------------------------------------------------

func BountyCount() int     { return len(bounties) }
func TotalLocked() int64   { return totalLocked }
func TotalPaid() int64     { return totalPaid }
func TotalRefunded() int64 { return totalRefund }

func StatusOf(id int) string { return mustBounty(id).Status }

// ExportJSON returns one bounty as JSON, for agents and scripts.
func ExportJSON(id int) string {
	b := mustBounty(id)
	var sb strings.Builder
	sb.WriteString(`{"id":` + strconv.Itoa(b.ID))
	sb.WriteString(`,"poster":"` + b.Poster.String() + `"`)
	sb.WriteString(`,"title":` + strconv.Quote(b.Title))
	sb.WriteString(`,"reward_ugnot":` + strconv.FormatInt(b.Reward, 10))
	sb.WriteString(`,"status":"` + b.Status + `"`)
	sb.WriteString(`,"deadline":"` + b.Deadline.UTC().Format(time.RFC3339) + `"`)
	sb.WriteString(`,"review_ends":"` + b.reviewEnds().UTC().Format(time.RFC3339) + `"`)
	sb.WriteString(`,"submissions":[`)
	for i, s := range b.Subs {
		if i > 0 {
			sb.WriteString(",")
		}
		sb.WriteString(`{"n":` + strconv.Itoa(i) + `,"worker":"` + s.Worker.String() + `","link":` + strconv.Quote(s.Link) + `,"rejected":` + strconv.FormatBool(s.Rejected) + `}`)
	}
	sb.WriteString(`],"winner":` + strconv.Itoa(b.Winner) + `}`)
	return sb.String()
}

func gnot(u int64) string {
	whole := u / 1000000
	frac := u % 1000000
	if frac == 0 {
		return strconv.FormatInt(whole, 10) + " GNOT"
	}
	f := strconv.FormatInt(frac+1000000, 10)[1:]
	f = strings.TrimRight(f, "0")
	return strconv.FormatInt(whole, 10) + "." + f + " GNOT"
}
