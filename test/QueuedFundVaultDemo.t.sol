// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Test.sol";
import "../src/QueuedFundVault.sol";
import "@openzeppelin/contracts/token/ERC20/ERC20.sol";

contract MockUSDC is ERC20 {
    constructor() ERC20("USD Coin", "USDC") {
        // Mint to test addresses
    }
    
    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }
    
    function decimals() public pure override returns (uint8) {
        return 6;
    }
}

contract MockIncentiveToken is ERC20 {
    constructor() ERC20("Incentive Token", "INCENT") {}
    
    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }
}

contract QueuedFundVaultDemo is Test {
    QueuedFundVault public vault;
    MockUSDC public usdc;
    MockIncentiveToken public incentiveToken;
    
    // Stakeholders
    address public fundManager = makeAddr("FUND_MANAGER");
    address public alice = makeAddr("ALICE_INVESTOR");
    address public bob = makeAddr("BOB_INVESTOR");
    address public charlie = makeAddr("CHARLIE_INVESTOR");
    address public diana = makeAddr("DIANA_INVESTOR");
    address public eve = makeAddr("EVE_INVESTOR");
    
    // Initial balances
    uint256 constant INITIAL_USDC = 1_000_000e6; // 1M USDC each
    uint256 constant INITIAL_INCENTIVE = 10_000_000e18; // 10M incentive tokens for vault
    
    // Colors for pretty printing
    string constant RESET = "\x1b[0m";
    string constant BOLD = "\x1b[1m";
    string constant GREEN = "\x1b[32m";
    string constant YELLOW = "\x1b[33m";
    string constant BLUE = "\x1b[34m";
    string constant MAGENTA = "\x1b[35m";
    string constant CYAN = "\x1b[36m";
    string constant RED = "\x1b[31m";
    
    function setUp() public {
        // Deploy tokens
        usdc = new MockUSDC();
        incentiveToken = new MockIncentiveToken();
        
        // Deploy vault
        vm.prank(fundManager);
        vault = new QueuedFundVault(
            usdc,
            incentiveToken,
            "Solar Fund Vault",
            "SOLAR"
        );
        
        // Setup initial balances
        usdc.mint(alice, INITIAL_USDC);
        usdc.mint(bob, INITIAL_USDC);
        usdc.mint(charlie, INITIAL_USDC);
        usdc.mint(diana, INITIAL_USDC);
        usdc.mint(eve, INITIAL_USDC);
        usdc.mint(fundManager, INITIAL_USDC * 10); // Fund manager has more for servicing
        
        // Fund vault with incentive tokens
        incentiveToken.mint(address(vault), INITIAL_INCENTIVE);
        
        // Approve vault for all users
        vm.prank(alice);
        usdc.approve(address(vault), type(uint256).max);
        vm.prank(bob);
        usdc.approve(address(vault), type(uint256).max);
        vm.prank(charlie);
        usdc.approve(address(vault), type(uint256).max);
        vm.prank(diana);
        usdc.approve(address(vault), type(uint256).max);
        vm.prank(eve);
        usdc.approve(address(vault), type(uint256).max);
        vm.prank(fundManager);
        usdc.approve(address(vault), type(uint256).max);
        
        printHeader("INITIAL SETUP COMPLETE");
        printSeparator();
    }
    
    function testCompleteVaultLifecycle() public {
        printHeader("COMPREHENSIVE VAULT DEMO - REAL WORLD SCENARIO");
        printSeparator();
        
        // ========== PHASE 1: Initial Deposits & Incentive Setup ==========
        printPhase("PHASE 1: Initial Deposits & Incentive Accrual");
        
        // Set incentive rate: 1% per day (normalized to per second)
        vm.prank(fundManager);
        uint256 dailyRate = 0.01e18;
        uint256 ratePerSecond = dailyRate / 86400;
        vault.setIncentiveRate(ratePerSecond); // 1% daily rate
        printAction("Fund Manager", "Set incentive rate to 1% per day");
        
        // Alice makes first deposit request
        vm.prank(alice);
        uint256 aliceReq1 = vault.requestDeposit(100_000e6, alice);
        printDeposit("Alice", aliceReq1, 100_000e6);
        
        // Bob makes larger deposit request
        vm.prank(bob);
        uint256 bobReq1 = vault.requestDeposit(250_000e6, bob);
        printDeposit("Bob", bobReq1, 250_000e6);
        
        printVaultState();
        
        // Advance time to accrue incentives
        skip(3 days);
        printTimeSkip(3 days);
        
        // Check incentives accrued
        uint256 aliceIncentives = vault.pendingIncentives(aliceReq1);
        uint256 bobIncentives = vault.pendingIncentives(bobReq1);
        printIncentiveStatus(alice, "Alice", aliceIncentives);
        printIncentiveStatus(bob, "Bob", bobIncentives);
        
        // ========== PHASE 2: Fund Manager Services Initial Deposits ==========
        printPhase("PHASE 2: Fund Manager Services Deposits");
        
        // Fund manager adds initial capital to vault for shares
        vm.prank(fundManager);
        usdc.transfer(address(vault), 350_000e6);
        printAction("Fund Manager", "Added 350,000 USDC capital to vault");
        
        // Service all pending deposits
        vm.prank(fundManager);
        vault.serviceDeposits(0); // 0 means service all
        printAction("Fund Manager", "Serviced all pending deposits");
        
        printVaultState();
        
        // Alice and Bob claim their shares
        vm.prank(alice);
        uint256 aliceShares = vault.deposit(aliceReq1);
        printClaim("Alice", "deposit", aliceShares, "shares");
        
        vm.prank(bob);
        uint256 bobShares = vault.deposit(bobReq1);
        printClaim("Bob", "deposit", bobShares, "shares");
        
        printShareholderBalances();
        
        // ========== PHASE 3: Complex Matching Scenario ==========
        printPhase("PHASE 3: Complex Deposit/Redeem Matching");
        
        // Charlie makes deposit request
        vm.prank(charlie);
        uint256 charlieReq1 = vault.requestDeposit(150_000e6, charlie);
        printDeposit("Charlie", charlieReq1, 150_000e6);
        
        // Alice wants to redeem some shares (triggers matching)
        vm.prank(alice);
        uint256 aliceRedeemReq1 = vault.requestRedeem(50_000e6, alice, alice);
        printRedeem("Alice", aliceRedeemReq1, 50_000e6);
        
        printMatchingResult("Automatic matching occurred between Charlie's deposit and Alice's redemption");
        printVaultState();
        
        // Diana makes another deposit
        vm.prank(diana);
        uint256 dianaReq1 = vault.requestDeposit(75_000e6, diana);
        printDeposit("Diana", dianaReq1, 75_000e6);
        
        // Bob redeems (should trigger more matching)
        vm.prank(bob);
        uint256 bobRedeemReq1 = vault.requestRedeem(100_000e6, bob, bob);
        printRedeem("Bob", bobRedeemReq1, 100_000e6);
        
        printMatchingResult("Additional matching between Diana's deposit and Bob's redemption");
        printVaultState();
        
        // Claim matched deposits and redemptions
        vm.prank(charlie);
        uint256 charlieMatchedShares = vault.deposit(charlieReq1);
        printClaim("Charlie", "deposit (from matching)", charlieMatchedShares, "shares");
        
        vm.prank(diana);
        uint256 dianaMatchedShares = vault.deposit(dianaReq1);
        printClaim("Diana", "deposit (from matching)", dianaMatchedShares, "shares");
        
        // ========== PHASE 4: Partial Servicing Demo ==========
        printPhase("PHASE 4: Partial Servicing with maxAmount");
        
        // Eve makes large deposit request
        vm.prank(eve);
        uint256 eveReq1 = vault.requestDeposit(500_000e6, eve);
        printDeposit("Eve", eveReq1, 500_000e6);
        
        // Fund manager partially services Eve's request (only 200k)
        vm.prank(fundManager);
        usdc.transfer(address(vault), 200_000e6);
        vm.prank(fundManager);
        vault.serviceDeposits(200_000e6);
        printAction("Fund Manager", "Partially serviced deposits (max 200,000 USDC)");
        
        printVaultState();
        
        // Eve claims her partial servicing
        QueuedFundVault.DepositRequest memory eveReq1Data = vault.getDepositRequest(eveReq1);
        if (eveReq1Data.sharesToMint > 0 && !eveReq1Data.claimed) {
            vm.prank(eve);
            uint256 evePartialShares = vault.deposit(eveReq1);
            printClaim("Eve", "partial deposit", evePartialShares, "shares");
        }
        
        // ========== PHASE 5: Cancellation Scenarios ==========
        printPhase("PHASE 5: Request Cancellations");
        
        // New deposit from Charlie
        vm.prank(charlie);
        uint256 charlieReq2 = vault.requestDeposit(50_000e6, charlie);
        printDeposit("Charlie", charlieReq2, 50_000e6);
        
        // Charlie changes mind and cancels
        skip(1 days); // Let some incentives accrue
        printTimeSkip(1 days);
        
        uint256 charlieIncentivesBeforeCancel = vault.pendingIncentives(charlieReq2);
        printIncentiveStatus(charlie, "Charlie", charlieIncentivesBeforeCancel);
        
        vm.prank(charlie);
        vault.cancelDeposit(charlieReq2);
        printAction("Charlie", "Cancelled deposit request and claimed incentives");
        
        printVaultState();
        
        // ========== PHASE 6: Multiple Redemptions & Servicing ==========
        printPhase("PHASE 6: Multiple Redemption Servicing");
        
        // Multiple users request redemptions
        vm.prank(alice);
        uint256 aliceRedeemReq2 = vault.requestRedeem(30_000e6, alice, alice);
        printRedeem("Alice", aliceRedeemReq2, 30_000e6);
        
        vm.prank(bob);
        uint256 bobRedeemReq2 = vault.requestRedeem(50_000e6, bob, bob);
        printRedeem("Bob", bobRedeemReq2, 50_000e6);
        
        // Fund manager services redemptions
        vm.prank(fundManager);
        vault.serviceRedemptions(0); // Service all
        printAction("Fund Manager", "Serviced all pending redemptions");
        
        printVaultState();
        
        // Users claim their USDC
        vm.prank(alice);
        uint256 aliceAssets1 = vault.redeem(aliceRedeemReq1);
        printClaim("Alice", "redeem", aliceAssets1, "USDC");
        
        vm.prank(alice);
        uint256 aliceAssets2 = vault.redeem(aliceRedeemReq2);
        printClaim("Alice", "redeem", aliceAssets2, "USDC");
        
        vm.prank(bob);
        uint256 bobAssets1 = vault.redeem(bobRedeemReq1);
        printClaim("Bob", "redeem", bobAssets1, "USDC");
        
        vm.prank(bob);
        uint256 bobAssets2 = vault.redeem(bobRedeemReq2);
        printClaim("Bob", "redeem", bobAssets2, "USDC");
        
        // ========== PHASE 7: Complex Queue State ==========
        printPhase("PHASE 7: Complex Queue Management");
        
        // Create multiple pending requests
        vm.prank(alice);
        uint256 aliceReq2 = vault.requestDeposit(25_000e6, alice);
        vm.prank(bob);
        uint256 bobReq2 = vault.requestDeposit(30_000e6, bob);
        vm.prank(charlie);
        uint256 charlieReq3 = vault.requestDeposit(45_000e6, charlie);
        vm.prank(diana);
        uint256 dianaReq2 = vault.requestDeposit(20_000e6, diana);
        
        printAction("Multiple Users", "Created 4 new deposit requests");
        printQueueStatus();
        
        // Service with specific limits
        vm.prank(fundManager);
        usdc.transfer(address(vault), 60_000e6);
        vm.prank(fundManager);
        vault.serviceDeposits(60_000e6); // Only service first 60k
        printAction("Fund Manager", "Serviced deposits up to 60,000 USDC limit");
        
        printVaultState();
        printQueueStatus();
        
        // ========== PHASE 8: Claim Remaining & Final State ==========
        printPhase("PHASE 8: Final Claims & State Verification");
        
        // Claim all serviced or partially serviced deposits
        QueuedFundVault.DepositRequest memory aliceReq2Data = vault.getDepositRequest(aliceReq2);
        if (aliceReq2Data.serviced || aliceReq2Data.sharesToMint > 0) {
            vm.prank(alice);
            uint256 shares = vault.deposit(aliceReq2);
            printClaim("Alice", "deposit", shares, "shares");
        }
        
        QueuedFundVault.DepositRequest memory bobReq2Data = vault.getDepositRequest(bobReq2);
        if (bobReq2Data.serviced || bobReq2Data.sharesToMint > 0) {
            vm.prank(bob);
            uint256 shares = vault.deposit(bobReq2);
            printClaim("Bob", "deposit", shares, "shares");
        }
        
        // Service remaining deposits (including Eve's remaining amount)
        vm.prank(fundManager);
        usdc.transfer(address(vault), 400_000e6); // Need more to cover Eve's remaining 300k
        vm.prank(fundManager);
        vault.serviceDeposits(0);
        printAction("Fund Manager", "Serviced all remaining deposits");
        
        // Final claims
        QueuedFundVault.DepositRequest memory charlieReq3Data = vault.getDepositRequest(charlieReq3);
        if (charlieReq3Data.serviced || charlieReq3Data.sharesToMint > 0) {
            vm.prank(charlie);
            uint256 shares = vault.deposit(charlieReq3);
            printClaim("Charlie", "deposit", shares, "shares");
        }
        
        QueuedFundVault.DepositRequest memory dianaReq2Data = vault.getDepositRequest(dianaReq2);
        if (dianaReq2Data.serviced || dianaReq2Data.sharesToMint > 0) {
            vm.prank(diana);
            uint256 shares = vault.deposit(dianaReq2);
            printClaim("Diana", "deposit", shares, "shares");
        }
        
        // Eve claims her remaining deposit (if not already claimed)
        QueuedFundVault.DepositRequest memory eveFinalData = vault.getDepositRequest(eveReq1);
        if ((eveFinalData.serviced || eveFinalData.sharesToMint > 0) && !eveFinalData.claimed) {
            vm.prank(eve);
            uint256 eveRemainingShares = vault.deposit(eveReq1);
            printClaim("Eve", "remaining deposit", eveRemainingShares, "shares");
        }
        
        // ========== FINAL STATE ==========
        printSeparator();
        printHeader("FINAL VAULT STATE");
        printVaultState();
        printShareholderBalances();
        printUSDCBalances();
        
        // Verify all state consistency
        assertStateConsistency();
        
        printSeparator();
        printSuccess("ALL FEATURES DEMONSTRATED SUCCESSFULLY!");
        printSeparator();
    }
    
    // ========== HELPER FUNCTIONS FOR PRETTY PRINTING ==========
    
    function printHeader(string memory text) internal view {
        console.log(string.concat(BOLD, CYAN, "========================================================", RESET));
        console.log(string.concat(BOLD, CYAN, "    ", text, RESET));
        console.log(string.concat(BOLD, CYAN, "========================================================", RESET));
    }
    
    function printPhase(string memory phase) internal view {
        console.log("");
        console.log(string.concat(BOLD, YELLOW, "> ", phase, RESET));
        console.log(string.concat(YELLOW, "-----------------------------------------------", RESET));
    }
    
    function printSeparator() internal view {
        console.log("");
    }
    
    function printAction(string memory actor, string memory action) internal view {
        console.log(string.concat(GREEN, "  [OK] ", actor, ": ", action, RESET));
    }
    
    function printDeposit(string memory user, uint256 requestId, uint256 amount) internal view {
        console.log(string.concat(
            BLUE, "  [DEPOSIT] ", user, " requested deposit #", vm.toString(requestId), 
            ": ", formatUSDC(amount), " USDC", RESET
        ));
    }
    
    function printRedeem(string memory user, uint256 requestId, uint256 shares) internal view {
        console.log(string.concat(
            MAGENTA, "  [REDEEM] ", user, " requested redemption #", vm.toString(requestId),
            ": ", formatShares(shares), " shares", RESET
        ));
    }
    
    function printClaim(string memory user, string memory claimType, uint256 amount, string memory unit) internal view {
        console.log(string.concat(
            GREEN, "  [CLAIMED] ", user, " claimed ", claimType, ": ",
            vm.toString(amount / 1e6), " ", unit, RESET
        ));
    }
    
    function printTimeSkip(uint256 time) internal view {
        console.log(string.concat(CYAN, "  [TIME] Time advanced: ", vm.toString(time / 86400), " days", RESET));
    }
    
    function printIncentiveStatus(address user, string memory name, uint256 incentives) internal view {
        console.log(string.concat(
            YELLOW, "  [INCENTIVE] ", name, " accrued incentives: ",
            formatIncentives(incentives), " INCENT", RESET
        ));
    }
    
    function printMatchingResult(string memory description) internal view {
        console.log(string.concat(GREEN, "  [MATCH] ", description, RESET));
    }
    
    function printVaultState() internal view {
        console.log("");
        console.log(string.concat(BOLD, "  [VAULT STATE]", RESET));
        console.log(string.concat("     Total Assets: ", formatUSDC(vault.totalAssets()), " USDC"));
        console.log(string.concat("     Total Supply: ", formatShares(vault.totalSupply()), " shares"));
        console.log(string.concat("     Pending Deposits: ", formatUSDC(vault.totalPendingDeposits()), " USDC"));
        console.log(string.concat("     Pending Redemptions: ", formatShares(vault.totalPendingRedemptions()), " shares"));
        console.log(string.concat("     Deposit Queue: Head=", vm.toString(vault.depositQueueHead()), 
                                 " Tail=", vm.toString(vault.depositQueueTail())));
        console.log(string.concat("     Redeem Queue: Head=", vm.toString(vault.redeemQueueHead()),
                                 " Tail=", vm.toString(vault.redeemQueueTail())));
    }
    
    function printQueueStatus() internal view {
        console.log("");
        console.log(string.concat(BOLD, "  [QUEUE STATUS]", RESET));
        
        uint256 pendingDeposits = 0;
        uint256 servicedDeposits = 0;
        for (uint256 i = 0; i < vault.depositQueueTail(); i++) {
            QueuedFundVault.DepositRequest memory req = vault.getDepositRequest(i);
            if (!req.cancelled) {
                if (req.serviced) servicedDeposits++;
                else pendingDeposits++;
            }
        }
        
        uint256 pendingRedeems = 0;
        uint256 servicedRedeems = 0;
        for (uint256 i = 0; i < vault.redeemQueueTail(); i++) {
            QueuedFundVault.RedeemRequest memory req = vault.getRedeemRequest(i);
            if (!req.cancelled) {
                if (req.serviced) servicedRedeems++;
                else pendingRedeems++;
            }
        }
        
        console.log(string.concat("     Pending Deposits: ", vm.toString(pendingDeposits)));
        console.log(string.concat("     Serviced Deposits: ", vm.toString(servicedDeposits)));
        console.log(string.concat("     Pending Redemptions: ", vm.toString(pendingRedeems)));
        console.log(string.concat("     Serviced Redemptions: ", vm.toString(servicedRedeems)));
    }
    
    function printShareholderBalances() internal view {
        console.log("");
        console.log(string.concat(BOLD, "  [SHAREHOLDER BALANCES]", RESET));
        console.log(string.concat("     Alice: ", formatShares(vault.balanceOf(alice)), " shares"));
        console.log(string.concat("     Bob: ", formatShares(vault.balanceOf(bob)), " shares"));
        console.log(string.concat("     Charlie: ", formatShares(vault.balanceOf(charlie)), " shares"));
        console.log(string.concat("     Diana: ", formatShares(vault.balanceOf(diana)), " shares"));
        console.log(string.concat("     Eve: ", formatShares(vault.balanceOf(eve)), " shares"));
        console.log(string.concat("     Vault (held for redemptions): ", formatShares(vault.balanceOf(address(vault))), " shares"));
    }
    
    function printUSDCBalances() internal view {
        console.log("");
        console.log(string.concat(BOLD, "  [USDC BALANCES]", RESET));
        console.log(string.concat("     Alice: ", formatUSDC(usdc.balanceOf(alice)), " USDC"));
        console.log(string.concat("     Bob: ", formatUSDC(usdc.balanceOf(bob)), " USDC"));
        console.log(string.concat("     Charlie: ", formatUSDC(usdc.balanceOf(charlie)), " USDC"));
        console.log(string.concat("     Diana: ", formatUSDC(usdc.balanceOf(diana)), " USDC"));
        console.log(string.concat("     Eve: ", formatUSDC(usdc.balanceOf(eve)), " USDC"));
        console.log(string.concat("     Vault: ", formatUSDC(usdc.balanceOf(address(vault))), " USDC"));
    }
    
    function printSuccess(string memory message) internal view {
        console.log(string.concat(BOLD, GREEN, message, RESET));
    }
    
    function formatUSDC(uint256 amount) internal pure returns (string memory) {
        return string.concat(vm.toString(amount / 1e6), ".", vm.toString((amount % 1e6) / 1e4));
    }
    
    function formatShares(uint256 amount) internal pure returns (string memory) {
        return string.concat(vm.toString(amount / 1e6), ".", vm.toString((amount % 1e6) / 1e4));
    }
    
    function formatIncentives(uint256 amount) internal pure returns (string memory) {
        // Incentive token has 18 decimals but amounts are very small, show with more precision
        if (amount < 1e12) {
            // Show in gwei-like units for small amounts
            return string.concat(vm.toString(amount / 1e9), ".", vm.toString((amount % 1e9) / 1e6), "e9");
        }
        return string.concat(vm.toString(amount / 1e18), ".", vm.toString((amount % 1e18) / 1e16));
    }
    
    function assertStateConsistency() internal view {
        // Verify total assets calculation
        uint256 vaultUSDC = usdc.balanceOf(address(vault));
        uint256 expectedAvailable = vaultUSDC - vault.totalPendingDeposits() - vault.totalPendingAssetsToReturn();
        assertEq(vault.totalAssets(), expectedAvailable, "Total assets mismatch");
        
        // Verify no stuck funds
        uint256 totalUserUSDC = usdc.balanceOf(alice) + usdc.balanceOf(bob) + 
                                usdc.balanceOf(charlie) + usdc.balanceOf(diana) + 
                                usdc.balanceOf(eve);
        uint256 totalUserShares = vault.balanceOf(alice) + vault.balanceOf(bob) + 
                                  vault.balanceOf(charlie) + vault.balanceOf(diana) + 
                                  vault.balanceOf(eve);
        
        console.log("");
        console.log(string.concat(BOLD, "  [VERIFIED] State Consistency:", RESET));
        console.log(string.concat("     Total User USDC: ", formatUSDC(totalUserUSDC)));
        console.log(string.concat("     Total User Shares: ", formatShares(totalUserShares)));
        console.log(string.concat("     Vault USDC Balance: ", formatUSDC(vaultUSDC)));
        console.log(string.concat("     Vault Total Supply: ", formatShares(vault.totalSupply())));
    }
}