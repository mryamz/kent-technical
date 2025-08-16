// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Script.sol";
import "../src/QueuedFundVault.sol";
import "../src/mocks/MockERC20.sol";

contract DeployQueuedFundVault is Script {
    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        address usdcAddress = vm.envOr("USDC_ADDRESS", address(0));
        address incentiveTokenAddress = vm.envOr("INCENTIVE_TOKEN_ADDRESS", address(0));
        
        vm.startBroadcast(deployerPrivateKey);
        
        IERC20 usdc;
        IERC20 incentiveToken;
        
        if (usdcAddress == address(0)) {
            console.log("Deploying mock USDC...");
            MockERC20 mockUsdc = new MockERC20("USD Coin", "USDC", 6);
            usdc = IERC20(address(mockUsdc));
            console.log("Mock USDC deployed at:", address(usdc));
        } else {
            usdc = IERC20(usdcAddress);
            console.log("Using existing USDC at:", usdcAddress);
        }
        
        if (incentiveTokenAddress == address(0)) {
            console.log("Deploying mock Incentive Token...");
            MockERC20 mockIncentive = new MockERC20("Incentive Token", "INCENT", 18);
            incentiveToken = IERC20(address(mockIncentive));
            console.log("Mock Incentive Token deployed at:", address(incentiveToken));
        } else {
            incentiveToken = IERC20(incentiveTokenAddress);
            console.log("Using existing Incentive Token at:", incentiveTokenAddress);
        }
        
        console.log("Deploying QueuedFundVault...");
        QueuedFundVault vault = new QueuedFundVault(
            usdc,
            incentiveToken,
            "Queued Fund Vault",
            "QFV"
        );
        console.log("QueuedFundVault deployed at:", address(vault));
        
        console.log("Setting initial incentive rate to 0.001% per second...");
        vault.setIncentiveRate(1e13);
        
        vm.stopBroadcast();
        
        console.log("\nDeployment Summary:");
        console.log("===================");
        console.log("USDC:", address(usdc));
        console.log("Incentive Token:", address(incentiveToken));
        console.log("Vault:", address(vault));
        console.log("Fund Manager:", vault.owner());
    }
}