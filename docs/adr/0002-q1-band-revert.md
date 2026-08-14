# Q1: revert on band breach for the first ship

A fill outside the Commit Band can revert, or it can fill at the band edge and fold the excess into the premium. Revert is a griefing vector (push price to block someone else's settle) and a worse swapper experience. Edge-fill is strictly better and needs more delta accounting.

We ship revert first. D0 is the accounting spike; if that spike is clean we still do not spend D6 on edge-fill until revert, the claims tests, and the adversary harness are green. Edge-fill stays the documented stretch.
