Title: Parametric insurance contracts for disaster data and geofenced payouts

Summary

- Introduces two Clarity contracts for a parametric insurance platform:
  - disaster-monitoring-oracle: Records validated disaster events (earthquake, hurricane, flood) with geo-coordinates and metadata
  - geofenced-claim-system: Registers properties and policies, computes premiums, and automates payouts based on event intensity thresholds
- Implements clear separation of concerns with read-only queries and admin/operator controls
- Uses integer-based geo coordinates for precision and deterministic calculations

What’s included

- Contracts
  - contracts/disaster-monitoring-oracle.clar
  - contracts/geofenced-claim-system.clar
- Config
  - Clarinet.toml (updated with new contracts)
  - package.json
- Docs
  - README.md (project overview)
  - PR-DETAILS.md (this file)

Testing and validation

- Contracts validate with `clarinet check` locally
- Warnings are retained for visibility into user-supplied input handling; types are checked and core invariants are enforced with asserts

Design choices

- No cross-contract calls or trait usage per requirements
- Integer-based coordinates using 1e6 scaling for deterministic geo logic
- Parametric payout schedule based on intensity thresholds: 50% at threshold, 75% at 1.5x, 100% at 2x
- Regional indexing for faster event/policy lookup without heavy on-chain iteration

Operational notes

- Use `add-oracle-operator` to authorize oracles to submit and verify events
- Use `add-admin` to authorize admins to fund the pool and process payouts
- Ensure `deposit-funds` is used to top up the payout pool before processing claims

Limitations

- Oracle verification is simplified to boolean verified with a confidence score
- Zone-based lookups return lists that should be filtered off-chain for precise matching

Next steps

- Add unit tests for edge cases around threshold boundaries and policy status transitions
- Extend payout logic to support graduated schedules by peril type
- Provide simple CLI scripts to submit events and create policies
