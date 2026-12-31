# DeFi Vault Stateful Invariant & Exploit-Proof Foundry Suite

Production Foundry (`Solidity 0.8.24`) stateful fuzzing harness built for DeFi lending, yield-streaming, and ERC-4626 tranche protocols. Demonstrates multi-actor handler testing, ghost-variable conservation checks, `fail_on_revert = true`, and a side-by-side exploit regression proof.

## Verified `forge test -vv` Output
- **`DonationExploitComparisonTest::test_ExploitSucceedsOnVulnerable_BlockedOnHardened`** - `[PASS]` (reproduces 100% victim share theft on `0`-offset vault and proves `>99.9%` principal preservation on `1e6` virtual-share hardened vault)
- **`HardenedVaultInvariantTest`** - `[PASS]` across **`128 runs` / `4,096 stateful calls` / `0 reverts` / `0 discards`** (`deposit`: 835, `donateDirectly`: 795, `redeem`: 822, `streamYield`: 817, `warpTime`: 827)

## Invariants Verified Across Random Multi-Actor Call Sequences
- **Share Conservation:** `sum(actorBalances) == totalSupply`
- **Streaming Solvency:** `asset.balanceOf(vault) == totalAssets() + unaccruedYield()`
- **Global Asset Conservation:** `deposited + yieldStreamed + donated - redeemed == vaultBalance`
- **Anti-Inflation Protection:** `>= 1 USDC` deposit never rounds down to `0` shares even under adversarial direct token donations.

## Run Locally
```bash
forge test -vv
```