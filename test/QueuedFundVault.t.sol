// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Test.sol";
import "../src/QueuedFundVault.sol";
import "../src/mocks/MockERC20.sol";

contract QueuedFundVaultTest is Test {
    QueuedFundVault public vault;
    MockERC20 public usdc;
    MockERC20 public incentiveToken;
    
    address public fundManager = address(1);
    address public alice = address(2);
    address public bob = address(3);
    address public charlie = address(4);
    
    uint256 constant INITIAL_BALANCE = 10000e6;
    uint256 constant DEPOSIT_AMOUNT = 1000e6;
    uint256 constant REDEEM_AMOUNT = 500e18;
    
    event DepositRequested(address indexed depositor, uint256 indexed requestId, uint256 assets);
    event RedeemRequested(address indexed redeemer, uint256 indexed requestId, uint256 shares);
    event RequestsMatched(uint256 depositId, uint256 redeemId, uint256 amount);
    event DepositsServiced(uint256 fromId, uint256 toId, uint256 totalAssets, uint256 fulfillmentRatio);
    event RedemptionsServiced(uint256 fromId, uint256 toId, uint256 totalShares, uint256 fulfillmentRatio);

    function setUp() public {
        usdc = new MockERC20("USD Coin", "USDC", 6);
        incentiveToken = new MockERC20("Incentive Token", "INCENT", 18);
        
        vm.prank(fundManager);
        vault = new QueuedFundVault(
            usdc,
            incentiveToken,
            "Queued Fund Vault",
            "QFV"
        );
        
        usdc.mint(alice, INITIAL_BALANCE);
        usdc.mint(bob, INITIAL_BALANCE);
        usdc.mint(charlie, INITIAL_BALANCE);
        usdc.mint(address(vault), INITIAL_BALANCE);
        
        incentiveToken.mint(address(vault), 1000000e18);
        
        vm.prank(alice);
        usdc.approve(address(vault), type(uint256).max);
        vm.prank(bob);
        usdc.approve(address(vault), type(uint256).max);
        vm.prank(charlie);
        usdc.approve(address(vault), type(uint256).max);
    }

    function testDepositRequest() public {
        vm.prank(alice);
        uint256 requestId = vault.requestDeposit(DEPOSIT_AMOUNT, alice);
        
        assertEq(requestId, 0);
        assertEq(vault.totalPendingDeposits(), DEPOSIT_AMOUNT);
        assertEq(usdc.balanceOf(address(vault)), INITIAL_BALANCE + DEPOSIT_AMOUNT);
        
        QueuedFundVault.DepositRequest memory request = vault.getDepositRequest(requestId);
        assertEq(request.depositor, alice);
        assertEq(request.assets, DEPOSIT_AMOUNT);
        assertFalse(request.serviced);
        assertFalse(request.cancelled);
    }

    function testMultipleDepositRequests() public {
        vm.prank(alice);
        uint256 requestId1 = vault.requestDeposit(DEPOSIT_AMOUNT, alice);
        
        vm.prank(bob);
        uint256 requestId2 = vault.requestDeposit(DEPOSIT_AMOUNT * 2, bob);
        
        assertEq(requestId1, 0);
        assertEq(requestId2, 1);
        assertEq(vault.totalPendingDeposits(), DEPOSIT_AMOUNT * 3);
    }

    function testCancelDeposit() public {
        vm.prank(alice);
        uint256 requestId = vault.requestDeposit(DEPOSIT_AMOUNT, alice);
        
        uint256 balanceBefore = usdc.balanceOf(alice);
        
        vm.prank(alice);
        vault.cancelDeposit(requestId);
        
        assertEq(usdc.balanceOf(alice), balanceBefore + DEPOSIT_AMOUNT);
        assertEq(vault.totalPendingDeposits(), 0);
        
        QueuedFundVault.DepositRequest memory request = vault.getDepositRequest(requestId);
        assertTrue(request.cancelled);
    }

    function testServiceDeposits() public {
        vm.prank(alice);
        uint256 requestId1 = vault.requestDeposit(DEPOSIT_AMOUNT, alice);
        
        vm.prank(bob);
        uint256 requestId2 = vault.requestDeposit(DEPOSIT_AMOUNT * 2, bob);
        
        uint256 aliceBalanceBefore = vault.balanceOf(alice);
        uint256 bobBalanceBefore = vault.balanceOf(bob);
        
        vm.prank(fundManager);
        vault.serviceDeposits(0);
        
        QueuedFundVault.DepositRequest memory request1 = vault.getDepositRequest(requestId1);
        QueuedFundVault.DepositRequest memory request2 = vault.getDepositRequest(requestId2);
        
        assertTrue(request1.serviced);
        assertTrue(request2.serviced);
        
        // Now users must claim their shares
        vm.prank(alice);
        vault.deposit(requestId1);
        
        vm.prank(bob);
        vault.deposit(requestId2);
        
        assertGt(vault.balanceOf(alice), aliceBalanceBefore);
        assertGt(vault.balanceOf(bob), bobBalanceBefore);
    }

    function testClaimDepositShares() public {
        vm.prank(alice);
        uint256 requestId = vault.requestDeposit(DEPOSIT_AMOUNT, alice);
        
        uint256 sharesBefore = vault.balanceOf(alice);
        
        vm.prank(fundManager);
        vault.serviceDeposits(0);
        
        // Shares are NOT minted yet, only allocated
        uint256 sharesAfterService = vault.balanceOf(alice);
        assertEq(sharesAfterService, sharesBefore);
        
        // deposit() actually mints the shares
        vm.prank(alice);
        uint256 shares = vault.deposit(requestId);
        
        assertGt(shares, 0);
        assertGt(vault.balanceOf(alice), sharesBefore);
    }

    function testRedeemRequest() public {
        vm.prank(alice);
        uint256 depositId = vault.requestDeposit(DEPOSIT_AMOUNT, alice);
        
        vm.prank(fundManager);
        vault.serviceDeposits(0);
        
        // Must claim deposit first to get shares
        vm.prank(alice);
        vault.deposit(depositId);
        
        uint256 sharesToRedeem = vault.balanceOf(alice) / 2;
        
        vm.prank(alice);
        uint256 requestId = vault.requestRedeem(sharesToRedeem, alice, alice);
        
        assertEq(requestId, 0);
        assertEq(vault.totalPendingRedemptions(), sharesToRedeem);
        
        QueuedFundVault.RedeemRequest memory request = vault.getRedeemRequest(requestId);
        assertEq(request.redeemer, alice);
        assertEq(request.shares, sharesToRedeem);
        assertFalse(request.serviced);
        assertFalse(request.cancelled);
    }

    function testServiceRedemptions() public {
        vm.prank(alice);
        uint256 depositId = vault.requestDeposit(DEPOSIT_AMOUNT * 2, alice);
        
        vm.prank(fundManager);
        vault.serviceDeposits(0);
        
        // Claim deposit to get shares
        vm.prank(alice);
        vault.deposit(depositId);
        
        uint256 sharesToRedeem = vault.balanceOf(alice) / 2;
        
        vm.prank(alice);
        vault.requestRedeem(sharesToRedeem, alice, alice);
        
        vm.prank(fundManager);
        vault.serviceRedemptions(0);
        
        QueuedFundVault.RedeemRequest memory request = vault.getRedeemRequest(0);
        assertTrue(request.serviced);
        assertGt(request.assetsToReturn, 0);
    }

    function testClaimRedeemedAssets() public {
        vm.prank(alice);
        uint256 depositId = vault.requestDeposit(DEPOSIT_AMOUNT * 2, alice);
        
        vm.prank(fundManager);
        vault.serviceDeposits(0);
        
        // Claim deposit to get shares
        vm.prank(alice);
        vault.deposit(depositId);
        
        uint256 sharesToRedeem = vault.balanceOf(alice) / 2;
        
        vm.prank(alice);
        vault.requestRedeem(sharesToRedeem, alice, alice);
        
        vm.prank(fundManager);
        vault.serviceRedemptions(0);
        
        uint256 balanceBefore = usdc.balanceOf(alice);
        
        vm.prank(alice);
        uint256 assets = vault.redeem(0);
        
        assertGt(assets, 0);
        assertEq(usdc.balanceOf(alice), balanceBefore + assets);
    }

    function testFIFOMatching() public {
        // First give bob some shares by having him deposit and service
        vm.prank(bob);
        uint256 bobDepositId = vault.requestDeposit(DEPOSIT_AMOUNT * 2, bob);
        
        vm.prank(fundManager);
        vault.serviceDeposits(0);
        
        // Bob claims his shares
        vm.prank(bob);
        vault.deposit(bobDepositId);
        
        uint256 bobShares = vault.balanceOf(bob);
        
        // Now alice requests deposit
        vm.prank(alice);
        uint256 depositId = vault.requestDeposit(DEPOSIT_AMOUNT, alice);
        
        // Bob requests redeem - should auto-match with alice's deposit
        vm.prank(bob);
        uint256 redeemId = vault.requestRedeem(bobShares / 2, bob, bob);
        
        // Check that matching occurred
        QueuedFundVault.DepositRequest memory depositRequest = vault.getDepositRequest(depositId);
        QueuedFundVault.RedeemRequest memory redeemRequest = vault.getRedeemRequest(redeemId);
        
        // Check that matching allocated shares/assets for claim
        assertTrue(depositRequest.serviced || depositRequest.sharesToMint > 0 || 
                  redeemRequest.serviced || redeemRequest.assetsToReturn > 0);
                  
        // Users can now claim their matched allocations
        if (depositRequest.sharesToMint > 0) {
            vm.prank(alice);
            vault.deposit(depositId);
        }
        
        if (redeemRequest.assetsToReturn > 0) {
            vm.prank(bob);
            vault.redeem(redeemId);
        }
    }

    function testIncentiveAccrual() public {
        vm.prank(fundManager);
        vault.setIncentiveRate(1e15);
        
        vm.prank(alice);
        uint256 requestId = vault.requestDeposit(DEPOSIT_AMOUNT, alice);
        
        vm.warp(block.timestamp + 1000);
        
        uint256 pendingIncentives = vault.pendingIncentives(requestId);
        assertGt(pendingIncentives, 0);
        
        uint256 expectedIncentives = (DEPOSIT_AMOUNT * 1e15 * 1000) / 1e18;
        assertEq(pendingIncentives, expectedIncentives);
    }

    function testIncentiveClaimOnCancel() public {
        vm.prank(fundManager);
        vault.setIncentiveRate(1e15);
        
        vm.prank(alice);
        uint256 requestId = vault.requestDeposit(DEPOSIT_AMOUNT, alice);
        
        vm.warp(block.timestamp + 1000);
        
        uint256 incentivesBefore = incentiveToken.balanceOf(alice);
        
        vm.prank(alice);
        vault.cancelDeposit(requestId);
        
        uint256 incentivesAfter = incentiveToken.balanceOf(alice);
        assertGt(incentivesAfter, incentivesBefore);
    }

    function testComplexMatchingScenario() public {
        // First give charlie some shares
        vm.prank(charlie);
        uint256 charlieDepositId = vault.requestDeposit(3000e6, charlie);
        
        vm.prank(fundManager);
        vault.serviceDeposits(0);
        
        // Charlie claims shares
        vm.prank(charlie);
        vault.deposit(charlieDepositId);
        
        uint256 charlieShares = vault.balanceOf(charlie);
        
        // Now alice and bob request deposits
        vm.prank(alice);
        vault.requestDeposit(1000e6, alice);
        
        vm.prank(bob);
        vault.requestDeposit(2000e6, bob);
        
        // Charlie requests redeem - should match with deposits
        vm.prank(charlie);
        vault.requestRedeem(charlieShares / 2, charlie, charlie);
        
        // Some deposits should have been matched
        assertLt(vault.totalPendingDeposits(), 3000e6);
    }

    function testMultipleUsersDepositAndRedeem() public {
        vm.prank(alice);
        uint256 aliceDepositId = vault.requestDeposit(1000e6, alice);
        
        vm.prank(bob);
        uint256 bobDepositId = vault.requestDeposit(2000e6, bob);
        
        vm.prank(fundManager);
        vault.serviceDeposits(0);
        
        // Users claim their shares
        vm.prank(alice);
        vault.deposit(aliceDepositId);
        
        vm.prank(bob);
        vault.deposit(bobDepositId);
        
        uint256 aliceShares = vault.balanceOf(alice);
        uint256 bobShares = vault.balanceOf(bob);
        
        vm.prank(alice);
        vault.requestRedeem(aliceShares / 2, alice, alice);
        
        vm.prank(bob);
        vault.requestRedeem(bobShares / 3, bob, bob);
        
        vm.prank(fundManager);
        vault.serviceRedemptions(0);
        
        vm.prank(alice);
        uint256 aliceAssets = vault.redeem(0);
        
        vm.prank(bob);
        uint256 bobAssets = vault.redeem(1);
        
        assertGt(aliceAssets, 0);
        assertGt(bobAssets, 0);
    }

    function testCannotServiceIfNotOwner() public {
        vm.prank(alice);
        vault.requestDeposit(DEPOSIT_AMOUNT, alice);
        
        vm.prank(bob);
        vm.expectRevert();
        vault.serviceDeposits(0);
    }

    function testCannotCancelOthersDeposit() public {
        vm.prank(alice);
        uint256 requestId = vault.requestDeposit(DEPOSIT_AMOUNT, alice);
        
        vm.prank(bob);
        vm.expectRevert("Not owner");
        vault.cancelDeposit(requestId);
    }

    function testCannotClaimUnservicedDeposit() public {
        vm.prank(alice);
        uint256 requestId = vault.requestDeposit(DEPOSIT_AMOUNT, alice);
        
        vm.prank(alice);
        vm.expectRevert("Not serviced");
        vault.deposit(requestId);
    }

    function testRedeemWithAllowance() public {
        vm.prank(alice);
        uint256 depositId = vault.requestDeposit(DEPOSIT_AMOUNT, alice);
        
        vm.prank(fundManager);
        vault.serviceDeposits(0);
        
        // Alice claims her shares
        vm.prank(alice);
        vault.deposit(depositId);
        
        uint256 sharesToRedeem = vault.balanceOf(alice) / 2;
        
        vm.prank(alice);
        vault.approve(bob, sharesToRedeem);
        
        vm.prank(bob);
        uint256 requestId = vault.requestRedeem(sharesToRedeem, bob, alice);
        
        assertEq(vault.allowance(alice, bob), 0);
        
        QueuedFundVault.RedeemRequest memory request = vault.getRedeemRequest(requestId);
        assertEq(request.redeemer, bob);
    }
    
    function testTotalAssetsAccountingWithPendingRedemptions() public {
        // This test catches the critical accounting issue where totalAssets() 
        // doesn't subtract pending assets to return for serviced redemptions
        
        // Setup: Alice deposits and gets shares
        vm.prank(alice);
        uint256 depositId = vault.requestDeposit(DEPOSIT_AMOUNT, alice);
        
        vm.prank(fundManager);
        vault.serviceDeposits(0);
        
        vm.prank(alice);
        uint256 shares = vault.deposit(depositId);
        
        // Record initial state
        uint256 initialVaultBalance = usdc.balanceOf(address(vault));
        uint256 initialTotalAssets = vault.totalAssets();
        uint256 initialTotalSupply = vault.totalSupply();
        
        // Alice requests redemption of all her shares
        vm.prank(alice);
        uint256 redeemId = vault.requestRedeem(shares, alice, alice);
        
        // Fund manager services the redemption
        vm.prank(fundManager);
        vault.serviceRedemptions(0);
        
        // Get the actual assets to return from the request
        QueuedFundVault.RedeemRequest memory redeemRequest = vault.getRedeemRequest(redeemId);
        uint256 assetsToReturn = redeemRequest.assetsToReturn;
        
        // Critical check: After servicing redemption but before claim,
        // the assets are allocated to Alice but still in the vault
        uint256 vaultBalanceAfterService = usdc.balanceOf(address(vault));
        uint256 totalAssetsAfterService = vault.totalAssets();
        
        // The vault still holds the USDC
        assertEq(vaultBalanceAfterService, initialVaultBalance, "Vault balance should not change until claim");
        
        // But totalAssets() should reflect that these assets are spoken for
        // totalAssets = balance - pendingDeposits - pendingAssetsToReturn
        uint256 expectedTotalAssets = vaultBalanceAfterService - vault.totalPendingDeposits() - vault.totalPendingAssetsToReturn();
        assertEq(totalAssetsAfterService, expectedTotalAssets, "totalAssets should exclude pending redemptions");
        
        // The important check: totalAssets should be reduced by the amount allocated for redemption
        assertEq(totalAssetsAfterService, initialTotalAssets - assetsToReturn, "totalAssets should decrease by assets allocated to redemption");
        
        // After Alice claims, the vault balance decreases
        vm.prank(alice);
        uint256 assetsRedeemed = vault.redeem(redeemId);
        
        uint256 finalVaultBalance = usdc.balanceOf(address(vault));
        uint256 finalTotalAssets = vault.totalAssets();
        
        assertEq(finalVaultBalance, initialVaultBalance - assetsRedeemed, "Vault balance should decrease after claim");
        assertEq(assetsRedeemed, assetsToReturn, "Assets redeemed should match assets to return");
        
        // After claim, totalPendingAssetsToReturn should be reduced
        assertEq(vault.totalPendingAssetsToReturn(), 0, "No pending assets after claim");
    }
    
    function testTotalAssetsWithMatchedRequests() public {
        // Test totalAssets accounting when requests are matched
        
        // Alice deposits
        vm.prank(alice);
        uint256 depositId = vault.requestDeposit(DEPOSIT_AMOUNT, alice);
        
        vm.prank(fundManager);
        vault.serviceDeposits(0);
        
        vm.prank(alice);
        uint256 shares = vault.deposit(depositId);
        
        uint256 initialTotalAssets = vault.totalAssets();
        uint256 initialVaultBalance = usdc.balanceOf(address(vault));
        
        // Bob makes a deposit request
        vm.prank(bob);
        uint256 bobDepositId = vault.requestDeposit(DEPOSIT_AMOUNT, bob);
        
        // Alice requests redemption - should be matched with Bob's deposit
        vm.prank(alice);
        uint256 aliceRedeemId = vault.requestRedeem(shares, alice, alice);
        
        // After matching, totalAssets should account for:
        // 1. Bob's deposit was matched and consumed for Alice's redemption
        // 2. Alice's redemption assets are allocated (pending claim)
        uint256 totalAssetsAfterMatch = vault.totalAssets();
        uint256 vaultBalanceAfterMatch = usdc.balanceOf(address(vault));
        
        // Check the accounting:
        // Vault balance = initial + Bob's deposit
        assertEq(vaultBalanceAfterMatch, initialVaultBalance + DEPOSIT_AMOUNT, "Vault should hold initial + Bob's deposit");
        
        // totalAssets = balance - pendingDeposits - pendingAssetsToReturn
        // Since Bob's deposit was matched, pendingDeposits should be 0
        // Since Alice's redemption was matched, pendingAssetsToReturn should have the matched amount
        assertEq(vault.totalPendingDeposits(), 0, "No pending deposits after matching");
        assertGt(vault.totalPendingAssetsToReturn(), 0, "Should have pending assets to return");
        
        // The totalAssets calculation
        uint256 expectedTotalAssets = vaultBalanceAfterMatch - vault.totalPendingDeposits() - vault.totalPendingAssetsToReturn();
        assertEq(totalAssetsAfterMatch, expectedTotalAssets, "totalAssets calculation should be correct");
        
        // Bob claims his shares from the matched request
        vm.prank(bob);
        vault.deposit(bobDepositId);
        
        // Alice claims her assets from the matched request
        vm.prank(alice);
        vault.redeem(aliceRedeemId);
        
        // Final check - now everything is settled
        uint256 finalTotalAssets = vault.totalAssets();
        uint256 finalVaultBalance = usdc.balanceOf(address(vault));
        
        // After the matched swap:
        // - Bob deposited DEPOSIT_AMOUNT and got shares
        // - Alice redeemed shares and got DEPOSIT_AMOUNT back
        // So the vault should have: initial balance + Bob's deposit - Alice's redemption = initial balance + net 0 from matching
        // But Bob now has shares, so totalAssets reflects Bob's ownership
        assertEq(finalVaultBalance, initialVaultBalance, "Vault balance should be same as before matching");
        assertEq(finalTotalAssets, initialVaultBalance, "totalAssets should reflect Bob's share value");
    }
}