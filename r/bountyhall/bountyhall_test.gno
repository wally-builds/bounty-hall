package bountyhall

import (
	"chain"
	"chain/banker"
	"strings"
	"testing"
	"time"
)

var (
	poster = address("g1c0tcvwfha6jzrmrza26hxs8f9mx420vagz3sam")
	w1     = chain.PackageAddress("test/worker1")
	w2     = chain.PackageAddress("test/worker2")
	w3     = chain.PackageAddress("test/worker3")
)

func reset() {
	bounties = nil
	totalLocked = 0
	totalPaid = 0
	totalRefund = 0
}

func mustAbort(t *testing.T, what string, f func()) {
	t.Helper()
	if r := revive(f); r == nil {
		t.Fatalf("expected abort: %s", what)
	}
}

func fund(cur realm, amount int64) {
	testing.IssueCoins(chain.PackageAddress("gno.land/r/g1c0tcvwfha6jzrmrza26hxs8f9mx420vagz3sam/bountyhall"), chain.Coins{{Denom, 100000000}})
	testing.SetOriginSend(chain.Coins{{Denom, amount}})
}

func TestPostValidation(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewUserRealm(poster))
	testing.SetOriginSend(chain.Coins{{Denom, 999}})
	mustAbort(t, "reward below minimum", func() { Post(cross(cur), "t", "s", 24) })
	testing.SetOriginSend(chain.Coins{{"uatom", 5000000}})
	mustAbort(t, "wrong denom", func() { Post(cross(cur), "t", "s", 24) })
	testing.SetOriginSend(chain.Coins{{Denom, 5000000}})
	mustAbort(t, "empty title", func() { Post(cross(cur), "  ", "s", 24) })
	mustAbort(t, "deadline 0", func() { Post(cross(cur), "t", "s", 0) })
	mustAbort(t, "deadline too long", func() { Post(cross(cur), "t", "s", 2000) })
	id := Post(cross(cur), "Write a | README", "Explain the realm", 24)
	if id != 1 || BountyCount() != 1 || TotalLocked() != 5000000 {
		t.Fatalf("post state wrong: id=%d count=%d locked=%d", id, BountyCount(), TotalLocked())
	}
	if bounties[0].Title != "Write a / README" {
		t.Fatalf("title not sanitised: %q", bounties[0].Title)
	}
}

func TestSubmitAwardFlow(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewUserRealm(poster))
	fund(cur, 5000000)
	id := Post(cross(cur), "Translate docs", "EN to ZH", 24)

	mustAbort(t, "poster self-submit", func() { Submit(cross(cur), id, "https://x", "") })
	testing.SetRealm(testing.NewUserRealm(w1))
	n := Submit(cross(cur), id, "https://example.com/w1", "done")
	if n != 0 {
		t.Fatalf("first submission index = %d", n)
	}
	mustAbort(t, "double submit", func() { Submit(cross(cur), id, "https://again", "") })
	mustAbort(t, "non-poster award", func() { Award(cross(cur), id, 0) })
	testing.SetRealm(testing.NewUserRealm(w2))
	Submit(cross(cur), id, "https://example.com/w2", "")

	testing.SetRealm(testing.NewUserRealm(poster))
	mustAbort(t, "cancel after submissions", func() { Cancel(cross(cur), id) })
	mustAbort(t, "award unknown sub", func() { Award(cross(cur), id, 7) })
	out := Award(cross(cur), id, 1)
	if !strings.Contains(out, "5000000ugnot") {
		t.Fatalf("award output: %q", out)
	}
	if StatusOf(id) != StatusAwarded || TotalPaid() != 5000000 || TotalLocked() != 0 || bounties[0].Winner != 1 {
		t.Fatalf("award state wrong: %s paid=%d locked=%d", StatusOf(id), TotalPaid(), TotalLocked())
	}
	mustAbort(t, "award twice", func() { Award(cross(cur), id, 0) })
	testing.SetRealm(testing.NewUserRealm(w3))
	mustAbort(t, "submit to closed", func() { Submit(cross(cur), id, "https://late", "") })
}

func TestCancelNoSubs(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewUserRealm(poster))
	fund(cur, 2000000)
	id := Post(cross(cur), "Logo", "Make a logo", 5)
	testing.SetRealm(testing.NewUserRealm(w1))
	mustAbort(t, "stranger cancel", func() { Cancel(cross(cur), id) })
	testing.SetRealm(testing.NewUserRealm(poster))
	Cancel(cross(cur), id)
	if StatusOf(id) != StatusCancelled || TotalRefunded() != 2000000 || TotalLocked() != 0 {
		t.Fatalf("cancel state wrong")
	}
}

func TestRejectAndSettleSplit(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewUserRealm(poster))
	fund(cur, 1000001)
	id := Post(cross(cur), "Bug hunt", "Find bugs", 1)
	for _, w := range []address{w1, w2, w3} {
		testing.SetRealm(testing.NewUserRealm(w))
		Submit(cross(cur), id, "https://example.com/"+w.String()[:6], "")
	}
	testing.SetRealm(testing.NewUserRealm(poster))
	Reject(cross(cur), id, 2, "spam link")
	mustAbort(t, "settle too early", func() { Settle(cross(cur), id) })

	b := bounties[id-1]
	// Move the bounty into the past instead of moving the clock.
	b.Deadline = time.Now().Add(-time.Duration(ReviewWindowHrs+1) * time.Hour)
	mustAbort(t, "award after review window", func() { Award(cross(cur), id, 0) })
	testing.SetRealm(testing.NewUserRealm(w3))
	out := Settle(cross(cur), id)
	if !strings.Contains(out, "2 submitters") || StatusOf(id) != StatusSplit {
		t.Fatalf("settle output %q status %s", out, StatusOf(id))
	}
	if TotalPaid() != 1000001 || TotalLocked() != 0 {
		t.Fatalf("settle totals wrong: paid=%d locked=%d", TotalPaid(), TotalLocked())
	}
	mustAbort(t, "settle twice", func() { Settle(cross(cur), id) })
}

func TestSettleRefundWhenAllRejected(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewUserRealm(poster))
	fund(cur, 3000000)
	id := Post(cross(cur), "Design", "Banner", 2)
	testing.SetRealm(testing.NewUserRealm(w1))
	Submit(cross(cur), id, "https://spam", "")
	testing.SetRealm(testing.NewUserRealm(poster))
	Reject(cross(cur), id, 0, "off-topic")
	bounties[id-1].Deadline = time.Now().Add(-100 * time.Hour)
	mustAbort(t, "reject after deadline", func() { Reject(cross(cur), id, 0, "x") })
	out := Settle(cross(cur), id)
	if !strings.Contains(out, "refunded") || StatusOf(id) != StatusRefunded || TotalRefunded() != 3000000 {
		t.Fatalf("refund settle wrong: %q", out)
	}
}

func TestRenderAndJSON(cur realm, t *testing.T) {
	reset()
	if !strings.Contains(Render(""), "No bounties yet") {
		t.Fatalf("empty board render wrong")
	}
	testing.SetRealm(testing.NewUserRealm(poster))
	fund(cur, 1500000)
	id := Post(cross(cur), "Write tests", "Cover Settle", 48)
	testing.SetRealm(testing.NewUserRealm(w1))
	Submit(cross(cur), id, "https://github.com/x/y/pull/1", "PR")
	home := Render("")
	if !strings.Contains(home, "Write tests") || !strings.Contains(home, "1.5 GNOT") {
		t.Fatalf("home render: %s", home)
	}
	page := Render("bounty/1")
	if !strings.Contains(page, "Cover Settle") || !strings.Contains(page, "-func Submit") {
		t.Fatalf("bounty page: %s", page)
	}
	if !strings.Contains(Render("bounty/9"), "Not found") || !strings.Contains(Render("help"), "Settle") {
		t.Fatalf("not-found/help render wrong")
	}
	js := ExportJSON(1)
	if !strings.Contains(js, `"reward_ugnot":1500000`) || !strings.Contains(js, `"n":0`) {
		t.Fatalf("json: %s", js)
	}
}

func TestAwardMovesCoins(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewUserRealm(poster))
	fund(cur, 4000000)
	id := Post(cross(cur), "Pay check", "coins move", 3)
	testing.SetRealm(testing.NewUserRealm(w2))
	Submit(cross(cur), id, "https://example.com/pay", "")
	bk := banker.NewReadonlyBanker()
	before := bk.GetCoins(w2).AmountOf(Denom)
	testing.SetRealm(testing.NewUserRealm(poster))
	Award(cross(cur), id, 0)
	after := bk.GetCoins(w2).AmountOf(Denom)
	if after-before != 4000000 {
		t.Fatalf("worker balance moved by %d, want 4000000", after-before)
	}
}
