# QueuedFundVault - ERC-7540 Async Vault Implementation

## Overview

QueuedFundVault is an implementation of an asynchronous ERC-4626 vault following ERC-7540 patterns. It's designed for onchain funds that invest in illiquid, offchain assets like solar fields, bitcoin mines, and battery farms.

### Key Features

- **Asynchronous Deposits & Redemptions**: Requests are queued and processed by the fund manager to prevent dilution
- **FIFO Matching**: Automatic matching of deposit and redemption requests
- **Incentive Mechanism**: Depositors earn incentive tokens while waiting for their deposits to be serviced
- **Partial Servicing**: Fund manager can service requests partially with a maximum amount parameter
- **Non-dilutive**: New deposits don't dilute existing holders' yield

## Architecture

### Core Components

1. **Deposit Queue**: FIFO queue for deposit requests with incentive accrual
2. **Redemption Queue**: FIFO queue for redemption requests
3. **Matching Engine**: Automatically matches deposits with redemptions when possible
4. **Incentive System**: Configurable per-second accrual rate for pending deposits
5. **Service Functions**: Fund manager controls when to process queued requests

### Main Functions

#### For Users
- `requestDeposit(assets, receiver)`: Queue a deposit request
- `requestRedeem(shares, receiver, owner)`: Queue a redemption request
- `cancelDeposit(requestId)`: Cancel pending deposit request
- `cancelRedeem(requestId)`: Cancel pending redemption request
- `deposit(requestId)`: Claim vault shares after request is serviced
- `redeem(requestId)`: Claim assets after request is serviced

#### For Fund Manager
- `serviceDeposits(maxAmount)`: Process deposit queue (0 = process all)
- `serviceRedemptions(maxAmount)`: Process redemption queue (0 = process all)
- `setIncentiveRate(rate)`: Update incentive token accrual rate

## Installation

### Prerequisites
- [Foundry](https://getfoundry.sh/)
- Node.js & npm (for OpenZeppelin contracts)

### Setup
```bash
# Clone the repository
git clone <repository-url>
cd kent-technical

# Install dependencies
npm install
forge install

# Build contracts
forge build
```

## Testing

```bash
# Run all tests
forge test

# Run with verbosity
forge test -vvv

# Run specific test
forge test --match-test testDepositRequest

# Gas report
forge test --gas-report
```

## Deployment

### Local Deployment (Anvil)
```bash
# Start local node
anvil

# Deploy in another terminal
forge script script/DeployQueuedFundVault.s.sol --rpc-url http://localhost:8545 --private-key <anvil-private-key> --broadcast
```

### Testnet/Mainnet Deployment
```bash
# Set environment variables
export PRIVATE_KEY=<your-private-key>
export USDC_ADDRESS=<usdc-address> # Optional, will deploy mock if not set
export INCENTIVE_TOKEN_ADDRESS=<incentive-token-address> # Optional

# Deploy
forge script script/DeployQueuedFundVault.s.sol --rpc-url <rpc-url> --broadcast --verify
```

## Contract Interactions

### Using Cast
```bash
# Request deposit
cast send <vault-address> "requestDeposit(uint256,address)" 1000000000 <your-address> --private-key <key>

# Check deposit request
cast call <vault-address> "getDepositRequest(uint256)" 0

# Service deposits (fund manager only)
cast send <vault-address> "serviceDeposits(uint256)" 0 --private-key <manager-key>
```

## Security Considerations

- All functions use reentrancy guards
- Owner-only functions for critical operations
- SafeERC20 for token transfers
- Comprehensive test coverage
- FIFO matching prevents front-running

## Stretch Goals Implemented

✅ Partial servicing with `maxAmount` parameter
✅ Incentive token accrual mechanism
✅ FIFO matching between deposits and redemptions
✅ Comprehensive test suite

## Architecture Notes

The vault implements a two-phase commit pattern:
1. **Request Phase**: Users request deposits/redemptions, assets are locked
2. **Service Phase**: Fund manager processes requests at appropriate exchange rates
3. **Claim Phase**: Users claim their shares/assets

This design ensures:
- No dilution of existing holders
- Fair FIFO processing
- Incentive alignment through token rewards
- Flexibility for fund managers to deploy capital efficiently

## License

MIT
