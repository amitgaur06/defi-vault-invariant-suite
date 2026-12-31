// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {StdInvariant} from "forge-std/StdInvariant.sol";
import {MockUSDC} from "../src/MockUSDC.sol";
import {StreamingVault} from "../src/StreamingVault.sol";

contract VaultHandler is Test {
    MockUSDC public immutable usdc;
    StreamingVault public immutable vault;

    address[] public actors;
    uint256 public ghostDeposited;
    uint256 public ghostRedeemed;
    uint256 public ghostYieldStreamed;
    uint256 public ghostDonated;
    uint256 public ghostZeroShareDeposits;

    constructor(MockUSDC _usdc, StreamingVault _vault) {
        usdc = _usdc;
        vault = _vault;
        actors.push(makeAddr("alice"));
        actors.push(makeAddr("bob"));
        actors.push(makeAddr("charlie"));
        for (uint256 i; i < actors.length; ++i) {
            usdc.mint(actors[i], 10_000_000e6);
            vm.prank(actors[i]);
            usdc.approve(address(vault), type(uint256).max);
        }
    }

    function deposit(uint256 actorSeed, uint256 amount) external {
        address actor = actors[actorSeed % actors.length];
        uint256 bal = usdc.balanceOf(actor);
        if (bal < 1e6) return;
        amount = bound(amount, 1e6, bal < 500_000e6 ? bal : 500_000e6);

        vm.prank(actor);
        uint256 shares = vault.deposit(amount, actor);
        if (shares == 0) ghostZeroShareDeposits++;
        ghostDeposited += amount;
    }

    function redeem(uint256 actorSeed, uint256 shareFrac) external {
        address actor = actors[actorSeed % actors.length];
        uint256 bal = vault.balanceOf(actor);
        if (bal == 0) return;
        uint256 shares = bound(shareFrac, 1, bal);

        vm.prank(actor);
        uint256 assets = vault.redeem(shares, actor);
        ghostRedeemed += assets;
    }

    function streamYield(uint256 amount, uint64 duration) external {
        amount = bound(amount, 100e6, 25_000e6);
        duration = uint64(bound(duration, 1 hours, 7 days));
        usdc.mint(address(this), amount);
        usdc.approve(address(vault), amount);
        vault.notifyYield(amount, duration);
        ghostYieldStreamed += amount;
    }

    function donateDirectly(uint256 amount) external {
        amount = bound(amount, 1e6, 5_000e6);
        usdc.mint(address(vault), amount);
        ghostDonated += amount;
    }

    function warpTime(uint256 dt) external {
        dt = bound(dt, 1 minutes, 2 days);
        vm.warp(block.timestamp + dt);
    }

    function sumActorShares() external view returns (uint256 sum) {
        for (uint256 i; i < actors.length; ++i) {
            sum += vault.balanceOf(actors[i]);
        }
    }
}

contract HardenedVaultInvariantTest is StdInvariant, Test {
    MockUSDC public usdc;
    StreamingVault public vault;
    VaultHandler public handler;

    function setUp() public {
        usdc = new MockUSDC();
        vault = new StreamingVault(usdc, 1e6, 1);
        handler = new VaultHandler(usdc, vault);

        bytes4[] memory selectors = new bytes4[](5);
        selectors[0] = VaultHandler.deposit.selector;
        selectors[1] = VaultHandler.redeem.selector;
        selectors[2] = VaultHandler.streamYield.selector;
        selectors[3] = VaultHandler.donateDirectly.selector;
        selectors[4] = VaultHandler.warpTime.selector;

        targetSelector(FuzzSelector({addr: address(handler), selectors: selectors}));
        targetContract(address(handler));
    }

    function invariant_ShareConservation() public view {
        assertEq(handler.sumActorShares(), vault.totalSupply(), "Share supply mismatch");
    }

    function invariant_VaultSolvency() public view {
        assertEq(
            usdc.balanceOf(address(vault)),
            vault.totalAssets() + vault.unaccruedYield(),
            "Solvency accounting break"
        );
    }

    function invariant_GlobalAssetConservation() public view {
        uint256 expected = handler.ghostDeposited() + handler.ghostYieldStreamed() + handler.ghostDonated() - handler.ghostRedeemed();
        assertEq(usdc.balanceOf(address(vault)), expected, "Asset conservation broken");
    }

    function invariant_NoZeroShareDepositTheft() public view {
        assertEq(handler.ghostZeroShareDeposits(), 0, "Zero-share deposit theft occurred");
    }
}

contract DonationExploitComparisonTest is Test {
    function test_ExploitSucceedsOnVulnerable_BlockedOnHardened() public {
        MockUSDC usdc = new MockUSDC();
        StreamingVault vuln = new StreamingVault(usdc, 0, 0);
        StreamingVault safe = new StreamingVault(usdc, 1e6, 1);

        address attacker = makeAddr("attacker");
        address victim   = makeAddr("victim");
        usdc.mint(attacker, 50_000e6);
        usdc.mint(victim, 50_000e6);

        // 1. Attack Vulnerable Vault (0 virtual offset) -> steals 100% of victim deposit
        vm.startPrank(attacker);
        usdc.approve(address(vuln), type(uint256).max);
        vuln.deposit(1, attacker);
        usdc.transfer(address(vuln), 10_001e6);
        vm.stopPrank();

        vm.startPrank(victim);
        usdc.approve(address(vuln), type(uint256).max);
        uint256 victimSharesVuln = vuln.deposit(10_000e6, victim);
        vm.stopPrank();

        assertEq(victimSharesVuln, 0, "Victim minted 0 shares on vulnerable vault");

        // 2. Same Attack on Hardened Vault (1e6 virtual offset) -> victim retains >99.9%
        vm.startPrank(attacker);
        usdc.approve(address(safe), type(uint256).max);
        safe.deposit(1, attacker);
        usdc.transfer(address(safe), 10_001e6);
        vm.stopPrank();

        vm.startPrank(victim);
        usdc.approve(address(safe), type(uint256).max);
        uint256 victimSharesSafe = safe.deposit(10_000e6, victim);
        uint256 victimBackSafe   = safe.redeem(victimSharesSafe, victim);
        vm.stopPrank();

        assertGt(victimSharesSafe, 0, "Victim receives non-zero shares");
        assertGt(victimBackSafe, 9_990e6, "Victim retains >99.9% of deposit");
    }
}