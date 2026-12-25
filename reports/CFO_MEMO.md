# CFO Memo: Zippto Night Owl (00:00–04:00 IST)

**To:** CFO & Growth Lead | **From:** Data Analytics | **Period:** Weeks 9–16 (28 Sep – 22 Nov 2026 IST)

## Decision: **FIX & FOCUS — Keep Bengaluru & Mumbai, Right-Size Hyderabad & Gurugram, Do Not Run Unconditional Free Delivery**

Night delivery is **not fundamentally broken** on variable economics (+₹45.87/order before fixed store cost), but after **₹2,060,800** in fixed night-store costs it loses **₹714,893** (**₹-24.36/order** under Option B; **₹-34.44/order** if Zippto absorbs 100% of refunds). Rather than a blanket shutdown (which destroys high-repeat demand) or blanket expansion, keep 4-store night coverage in **Bengaluru & Mumbai** while consolidating night stores in **Hyderabad & Gurugram** (from 4 to 2 stores per city, cutting fixed cost by half until volume clears breakeven), and replace unconditional free delivery with a **minimum-order-value (MOV) waiver**.

## Three Pieces of Evidence

1. **Fixed store cost — not variable unit economics — causes the loss.** Every night order earns **+₹45.87** after goods margin (22%), discounts, refunds, delivery fee, rider (₹58), and packaging (₹7). At `₹2,300/store-night`, breakeven is **50.1 orders/store-night**. Overall night averages **32.7** (Bengaluru: **45.0**, CM **₹-4.69/order**; Hyderabad: **22.6**, CM **₹-54.67/order**). Day delivery generates **₹1.37 Cr** (**+₹94.88/order**).
2. **Demand is genuinely sticky and operationally fast.** Night accounts for **16.89%** of post-launch orders (**29,343**), with an **85.72% repeat rate** (**7,687 / 8,968** users placed 2+ night orders) and **80.31% on-time** delivery (vs. **66.58%** day). Night refund rate is higher (**2.72%** vs. **1.81%** day).
3. **Free delivery burns cash and suffers a sharp novelty decay.** Across 42,000 assigned users (SRM p=0.339, 100% waiver compliance), free delivery lifted night orders/user by **+14.85%** (0.7467 vs 0.6501, p=1.66e-10, 95% CI [+0.0670, +0.1262]) — **but the weekly lift decayed from +36.6% in Week 9 to -0.03% in Week 16** (slope **-4.26 pp/week**, p=0.002). Conversion lift was not significant (+1.67%, p=0.377). Waiving the ₹25 fee reduced **CM/order** by **₹24.57** (-35.74 vs -11.17, p=0.0005), worsening **CM/assigned user** by **₹-19.43** (p=5.1e-166).

## Risks & Limitations
- **Refund liability sensitivity:** Under Option A (if Zippto absorbs 100% of refunded GMV rather than clawing back only 22% margin), night CM worsens by **₹10.07/order** to **₹-34.44/order**.
- **Store-consolidation trade-off:** Halving night stores in Hyderabad/Gurugram raises delivery radius and could degrade the **80.31%** on-time SLA.
- **External validity / experiment horizon:** 8 weeks of data may not capture holiday spikes or long-run habit formation; day-order ITT spillover was **not** guaranteed to explain total retention.

## What Would Change This Decision
- **Expand back to 4 stores in Hyderabad/Gurugram** if sustained volume crosses **~50 orders/store-night** (or night store fixed cost drops below **~₹1,200/store-night**).
- **Shut down night delivery entirely** if accounting confirms Zippto bears **100% COGS of refunds** *and* night refund rates stay **>3%** without improving, *or* if consolidated stores cannot maintain **≥75% on-time**.
- **Re-run pricing test** comparing ₹0 unconditional vs **free delivery above ₹500–₹600 basket** to recover the ₹25 fee while preserving frequency lift.
