# Who should act next?

A stage describes the next piece of work. The first matching row wins. Facts such as purchase history and renewal exposure survive a change in owner. For example, L0139 has a high-severity escalation and a contract ending on 15 December. Service handles the issue and coordinates with Renewals. A second queue entry could trigger a sales message during the escalation.

| Order | Stage and entry condition | Owner and action | Priority |
|---:|---|---|---|
| 1 | **Support** — any Open, Pending or Escalated ticket | Service resolves the issue before outreach | P1 for High, Escalated or expiry in 0–14 days, else P2 |
| 2 | **Lapsed** — latest contract ended before today | Win-back investigates why the customer left | P2 |
| 3 | **Renewal** — latest contract ends in 0–60 days inclusive | Renewals confirms terms before expiry | P1 through day 14, else P2 |
| 4 | **Onboarding** — first order was 0–29 days ago | Customer Success (Onboarding) checks setup | P2 |
| 5 | **Active** — any remaining customer with an order | Account Management reviews usage and adoption | P3 |
| 6 | **Disqualified** — CRM says Disqualified | Marketing Nurture maintains exclusions. Contact fields are hidden. No outreach. | P3 |
| 7 | **Opportunity** — Qualification, Proposal or Negotiation exists | Sales advances a live deal | P1 |
| 8 | **Lost** — Lost status or a Closed Lost deal | Reactivation reviews loss reasons before recontact | P3 |
| 9 | **Dormant** — at least 90 days since the later of capture or last activity | Reactivation checks whether interest remains | P3 |
| 10 | **SQL** (sales-qualified lead) — Qualified status or score of at least 60 | Sales follows up on confirmed or strong intent | P1 |
| 11 | **MQL** (marketing-qualified lead) — score of at least 25 | Marketing Nurture develops interest | P2 |
| 12 | **Subscriber** — all remaining leads | Marketing Nurture monitors early interest | P3 |

**Sales** means Enterprise Sales at 500+ employees or a single open deal worth at least $50,000, where procurement may need specialist help. Inside Sales owns the rest. P1 means act today, P2 within two business days and P3 in the weekly review. Queue assignment alone never establishes consent.

## Score

Count each unique activity in the last 30 calendar days, including today. A demo request (60) warrants direct follow-up. A meeting (30) signals two-way engagement. A form (15) signals interest, while a logged call (10) may be outbound. A visit (3) and an email open (1) give weak evidence. The lookback lets old interest expire. These initial weights need conversion data for calibration.

## Questions for the business

- **Service takes precedence.** Should a pending low-severity ticket also pause renewal outreach?
- **One subscription per person.** Can people own independent contracts that need separate 60-day reminders?
- **Enterprise thresholds.** Do headcount or opportunity value determine specialist coverage, and are these the right cutoffs?
- **Qualification expires.** Should a rep's Qualified status remain actionable after 90 quiet days?
