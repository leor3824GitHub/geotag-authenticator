---
name: change-status-rule
description: Change how photos or projects get a public status such as CRYPTO_VERIFIED, DERIVED_MATCH, FLAGGED_DUPLICATE, CORROBORATED or DISCREPANCY_FLAGGED. Use for thresholds, eligibility, consensus counts or status wording.
argument-hint: "[status] [change]"
---

# Change Status Rule

A status is a public claim about a real project, so the rule, code, tests and wording must all agree.

1. **Get the user's decision** if the request does not settle the rule. Do not choose thresholds or eligibility silently.
2. **Consider abuse.** Could one person with several phones, a recycled photo or a fake location now earn or block a status?
3. **Write the rule** in the matching section of `CLAUDE.md`, and remove any open decision that it settles.
4. **Change the code:**
   - Consensus: `get_consensus` in `backend/store.py`
   - Photo matching: `find_exact` and `find_similar` in `backend/store.py`, and `verify_image` in `backend/main.py`
   - Limits: `backend/config.py`
5. **Test both sides** of the new limit, and that ineligible captures do not count.
6. **Update the wording** in `IMAGE_MESSAGES` (`backend/main.py`), and in `HEADLINES`, `CONSENSUS` and `captureChecks` (`web/index.html`). Describe the evidence; never state or imply fraud.
7. **Use the `run-checks` skill.** Tell the user that project statuses are calculated on request, so existing projects change at once.
