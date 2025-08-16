// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Test.sol";
import "../src/QueuedFundVault.sol";
import "../src/mocks/MockERC20.sol";

contract QueuedFundVaultIntegrationTest is Test {
    QueuedFundVault public vault;
    MockERC20 public usdc;
    MockERC20 public incentiveToken;
    
    address public fundManager = address(1);
    address public alice = address(2);
    address public bob = address(3);
    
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
        
        // Give users some USDC
        usdc.mint(alice, 10000e6);
        usdc.mint(bob, 10000e6);
        
        // Give vault some incentive tokens
        incentiveToken.mint(address(vault), 1000000e18);
        
        // Approve vault
        vm.prank(alice);
        usdc.approve(address(vault), type(uint256).max);
        vm.prank(bob);
        usdc.approve(address(vault), type(uint256).max);
    }

    function testBasicDepositFlow() public {
        // Alice requests deposit
        vm.prank(alice);
        uint256 requestId = vault.requestDeposit(1000e6, alice);
        
        console.log("Request ID:", requestId);
        console.log("Total pending deposits:", vault.totalPendingDeposits());
        
        // Fund manager services the deposit
        vm.prank(fundManager);
        vault.serviceDeposits(0);
        
        console.log("Alice balance before claim:", vault.balanceOf(alice));
        console.log("Total supply before claim:", vault.totalSupply());
        
        // Alice must claim shares after servicing (async pattern)
        vm.prank(alice);
        uint256 shares = vault.deposit(requestId);
        console.log("Shares claimed:", shares);
        
        // Now check alice got shares
        assertGt(vault.balanceOf(alice), 0, "Alice should have shares");
        assertEq(vault.balanceOf(alice), shares, "Alice balance should match claimed shares");
    }

    function testDepositAndRedeemFlow() public {
        // Alice deposits
        vm.prank(alice);
        uint256 depositId = vault.requestDeposit(1000e6, alice);
        
        vm.prank(fundManager);
        vault.serviceDeposits(0);
        
        // Alice must claim shares
        vm.prank(alice);
        vault.deposit(depositId);
        
        uint256 aliceShares = vault.balanceOf(alice);
        console.log("Alice shares after deposit:", aliceShares);
        
        // Alice requests redeem
        vm.prank(alice);
        uint256 redeemId = vault.requestRedeem(aliceShares / 2, alice, alice);
        
        console.log("Redeem request ID:", redeemId);
        console.log("Total pending redemptions:", vault.totalPendingRedemptions());
        
        // Fund manager services redemption
        vm.prank(fundManager);
        vault.serviceRedemptions(0);
        
        // Alice claims assets
        vm.prank(alice);
        uint256 assets = vault.redeem(redeemId);
        console.log("Assets redeemed:", assets);
        
        assertGt(assets, 0, "Should redeem some assets");
    }

    function testMatchingFlow() public {
        // First, give Bob some shares
        vm.prank(bob);
        uint256 bobDepositId = vault.requestDeposit(2000e6, bob);
        
        vm.prank(fundManager);
        vault.serviceDeposits(0);
        
        // Bob must claim shares
        vm.prank(bob);
        vault.deposit(bobDepositId);
        
        uint256 bobShares = vault.balanceOf(bob);
        console.log("Bob initial shares:", bobShares);
        
        // Alice requests deposit
        vm.prank(alice);
        uint256 depositId = vault.requestDeposit(1000e6, alice);
        
        console.log("Alice deposit ID:", depositId);
        console.log("Pending deposits before match:", vault.totalPendingDeposits());
        
        // Bob requests redeem - should match with Alice's deposit
        vm.prank(bob);
        uint256 redeemId = vault.requestRedeem(bobShares / 2, bob, bob);
        
        console.log("Bob redeem ID:", redeemId);
        console.log("Pending deposits after match:", vault.totalPendingDeposits());
        console.log("Pending redemptions after match:", vault.totalPendingRedemptions());
        
        // Check if matching occurred
        assertTrue(
            vault.totalPendingDeposits() < 1000e6 || 
            vault.totalPendingRedemptions() < bobShares / 2,
            "Matching should have occurred"
        );
    }
}