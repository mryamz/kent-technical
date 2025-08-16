// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "@openzeppelin/contracts/token/ERC20/extensions/ERC4626.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/math/Math.sol";
import "@openzeppelin/contracts/utils/math/SafeCast.sol";

contract QueuedFundVault is ERC4626, ReentrancyGuard, Ownable {
    using SafeERC20 for IERC20;
    using Math for uint256;
    using SafeCast for uint256;

    struct DepositRequest {
        address depositor;
        uint256 assets;
        uint256 timestamp;
        uint256 incentiveAccrued;
        uint256 lastIncentiveUpdate;
        bool serviced;
        bool cancelled;
        bool claimed;
        uint256 sharesToMint;
    }

    struct RedeemRequest {
        address redeemer;
        uint256 shares;
        uint256 timestamp;
        bool serviced;
        bool cancelled;
        bool claimed;
        uint256 assetsToReturn;
    }

    IERC20 public immutable incentiveToken;
    
    uint256 public depositQueueHead;
    uint256 public depositQueueTail;
    uint256 public redeemQueueHead;
    uint256 public redeemQueueTail;
    
    mapping(uint256 => DepositRequest) public depositQueue;
    mapping(uint256 => RedeemRequest) public redeemQueue;
    mapping(address => uint256[]) public userDepositRequests;
    mapping(address => uint256[]) public userRedeemRequests;
    
    uint256 public incentiveRatePerSecond;
    uint256 public totalPendingDeposits;
    uint256 public totalPendingRedemptions;
    uint256 public totalPendingAssetsToReturn;
    
    uint256 public constant MIN_DEPOSIT_AMOUNT = 1e6; // Minimum 1 USDC (6 decimals)
    uint256 public constant MIN_REDEEM_SHARES = 1e6;
    uint256 public constant MAX_BATCH_SIZE = 100; // Max iterations in loops
    
    uint256 public lastDepositServiceTime;
    uint256 public lastRedeemServiceTime;
    uint256 public depositFulfillmentRatio = 1e18;
    uint256 public redeemFulfillmentRatio = 1e18;
    
    event DepositRequested(address indexed depositor, uint256 indexed requestId, uint256 assets);
    event RedeemRequested(address indexed redeemer, uint256 indexed requestId, uint256 shares);
    event DepositCancelled(address indexed depositor, uint256 indexed requestId);
    event RedeemCancelled(address indexed redeemer, uint256 indexed requestId);
    event DepositsServiced(uint256 fromId, uint256 toId, uint256 totalAssets, uint256 fulfillmentRatio);
    event RedemptionsServiced(uint256 fromId, uint256 toId, uint256 totalShares, uint256 fulfillmentRatio);
    event DepositClaimed(address indexed depositor, uint256 indexed requestId, uint256 shares);
    event RedeemClaimed(address indexed redeemer, uint256 indexed requestId, uint256 assets);
    event IncentiveRateUpdated(uint256 newRate);
    event RequestsMatched(uint256 depositId, uint256 redeemId, uint256 amount);

    constructor(
        IERC20 _asset,
        IERC20 _incentiveToken,
        string memory _name,
        string memory _symbol
    ) ERC4626(_asset) ERC20(_name, _symbol) Ownable(msg.sender) {
        incentiveToken = _incentiveToken;
    }

    function requestDeposit(uint256 assets, address receiver) external nonReentrant returns (uint256 requestId) {
        require(assets >= MIN_DEPOSIT_AMOUNT, "Below minimum deposit");
        require(receiver != address(0), "Invalid receiver");
        
        IERC20(asset()).safeTransferFrom(msg.sender, address(this), assets);
        
        requestId = depositQueueTail++;
        depositQueue[requestId] = DepositRequest({
            depositor: receiver,
            assets: assets,
            timestamp: block.timestamp,
            incentiveAccrued: 0,
            lastIncentiveUpdate: block.timestamp,
            serviced: false,
            cancelled: false,
            claimed: false,
            sharesToMint: 0
        });
        
        userDepositRequests[receiver].push(requestId);
        totalPendingDeposits += assets;
        
        emit DepositRequested(receiver, requestId, assets);
        
        _attemptMatching();
    }

    function requestRedeem(uint256 shares, address receiver, address owner) external nonReentrant returns (uint256 requestId) {
        require(shares >= MIN_REDEEM_SHARES, "Below minimum redeem");
        require(receiver != address(0), "Invalid receiver");
        require(balanceOf(owner) >= shares, "Insufficient balance");
        
        if (msg.sender != owner) {
            uint256 currentAllowance = allowance(owner, msg.sender);
            require(currentAllowance >= shares, "Insufficient allowance");
            _approve(owner, msg.sender, currentAllowance - shares);
        }
        
        _transfer(owner, address(this), shares);
        
        requestId = redeemQueueTail++;
        redeemQueue[requestId] = RedeemRequest({
            redeemer: receiver,
            shares: shares,
            timestamp: block.timestamp,
            serviced: false,
            cancelled: false,
            claimed: false,
            assetsToReturn: 0
        });
        
        userRedeemRequests[receiver].push(requestId);
        totalPendingRedemptions += shares;
        
        emit RedeemRequested(receiver, requestId, shares);
        
        _attemptMatching();
    }

    function _attemptMatching() internal {
        uint256 currentDepositId = depositQueueHead;
        uint256 currentRedeemId = redeemQueueHead;
        uint256 iterations = 0;
        
        while (currentDepositId < depositQueueTail && currentRedeemId < redeemQueueTail && iterations < MAX_BATCH_SIZE) {
            iterations++;
            DepositRequest storage deposit = depositQueue[currentDepositId];
            RedeemRequest storage redeem = redeemQueue[currentRedeemId];
            
            if (deposit.serviced || deposit.cancelled) {
                currentDepositId++;
                continue;
            }
            if (redeem.serviced || redeem.cancelled) {
                currentRedeemId++;
                continue;
            }
            
            uint256 depositAssets = deposit.assets;
            uint256 redeemAssets = _convertToAssets(redeem.shares, Math.Rounding.Floor);
            
            if (depositAssets <= redeemAssets) {
                // Full deposit matched
                uint256 sharesToMatch = _convertToSharesWithInit(depositAssets, Math.Rounding.Floor);
                
                // Mark deposit as serviced and allocate shares for claim
                deposit.sharesToMint = sharesToMatch;
                deposit.serviced = true;
                _updateIncentives(currentDepositId);
                totalPendingDeposits -= depositAssets;
                
                // Update redeem request
                if (depositAssets < redeemAssets) {
                    // Partial redeem fulfillment
                    redeem.shares -= sharesToMatch;
                    redeem.assetsToReturn += depositAssets;
                    totalPendingAssetsToReturn += depositAssets;
                } else {
                    // Full redeem fulfillment
                    redeem.serviced = true;
                    redeem.assetsToReturn = depositAssets;
                    totalPendingRedemptions -= redeem.shares;
                    totalPendingAssetsToReturn += depositAssets;
                }
                
                emit RequestsMatched(currentDepositId, currentRedeemId, depositAssets);
                currentDepositId++;
                
                if (redeem.serviced) {
                    currentRedeemId++;
                }
            } else {
                // Full redeem matched, partial deposit
                
                // Calculate correct shares for the assets being matched
                uint256 sharesToMatch = _convertToSharesWithInit(redeemAssets, Math.Rounding.Floor);
                
                // Update deposit request
                deposit.assets -= redeemAssets;
                totalPendingDeposits -= redeemAssets;
                deposit.sharesToMint += sharesToMatch;
                _updateIncentives(currentDepositId);
                
                // Mark redeem as serviced
                redeem.serviced = true;
                redeem.assetsToReturn = redeemAssets;
                totalPendingRedemptions -= redeem.shares;
                totalPendingAssetsToReturn += redeemAssets;
                
                emit RequestsMatched(currentDepositId, currentRedeemId, redeemAssets);
                currentRedeemId++;
            }
        }
        
        // Only move queue heads to the first unprocessed request
        while (depositQueueHead < depositQueueTail) {
            DepositRequest storage req = depositQueue[depositQueueHead];
            if (!req.serviced && !req.cancelled) break;
            depositQueueHead++;
        }
        
        while (redeemQueueHead < redeemQueueTail) {
            RedeemRequest storage req = redeemQueue[redeemQueueHead];
            if (!req.serviced && !req.cancelled) break;
            redeemQueueHead++;
        }
    }

    function cancelDeposit(uint256 requestId) external nonReentrant {
        DepositRequest storage request = depositQueue[requestId];
        require(request.depositor == msg.sender, "Not owner");
        require(!request.serviced, "Already serviced");
        require(!request.cancelled, "Already cancelled");
        
        _updateIncentives(requestId);
        _claimIncentives(msg.sender, request.incentiveAccrued);
        
        request.cancelled = true;
        totalPendingDeposits -= request.assets;
        
        IERC20(asset()).safeTransfer(msg.sender, request.assets);
        
        emit DepositCancelled(msg.sender, requestId);
    }

    function cancelRedeem(uint256 requestId) external nonReentrant {
        RedeemRequest storage request = redeemQueue[requestId];
        require(request.redeemer == msg.sender, "Not owner");
        require(!request.serviced, "Already serviced");
        require(!request.cancelled, "Already cancelled");
        
        request.cancelled = true;
        totalPendingRedemptions -= request.shares;
        
        _transfer(address(this), msg.sender, request.shares);
        
        emit RedeemCancelled(msg.sender, requestId);
    }

    function serviceDeposits(uint256 maxAmount) external onlyOwner nonReentrant {
        uint256 totalAssetsProcessed = 0;
        uint256 totalSharesAllocated = 0;
        uint256 startId = depositQueueHead;
        uint256 endId = startId;
        uint256 iterations = 0;
        
        for (uint256 i = startId; i < depositQueueTail && iterations < MAX_BATCH_SIZE; i++) {
            iterations++;
            DepositRequest storage request = depositQueue[i];
            
            if (request.serviced || request.cancelled) continue;
            
            if (maxAmount > 0 && totalAssetsProcessed + request.assets > maxAmount) {
                // Handle partial servicing for remaining capacity
                if (maxAmount > totalAssetsProcessed) {
                    uint256 remainingCapacity = maxAmount - totalAssetsProcessed;
                    uint256 partialShares = _convertToSharesWithInit(remainingCapacity, Math.Rounding.Floor);
                    
                    _updateIncentives(i);
                    
                    // Partially service this request
                    request.assets -= remainingCapacity;
                    request.sharesToMint += partialShares;  // Accumulate partial allocations
                    
                    totalAssetsProcessed += remainingCapacity;
                    totalSharesAllocated += partialShares;
                    totalPendingDeposits -= remainingCapacity;
                }
                break;
            }
            
            _updateIncentives(i);
            
            uint256 sharesToAllocate = _convertToSharesWithInit(request.assets, Math.Rounding.Floor);
            request.sharesToMint = sharesToAllocate;
            request.serviced = true;
            
            totalAssetsProcessed += request.assets;
            totalSharesAllocated += sharesToAllocate;
            totalPendingDeposits -= request.assets;
            endId = i + 1;
        }
        
        if (totalAssetsProcessed > 0) {
            lastDepositServiceTime = block.timestamp;
            
            // Fulfillment ratio: how many shares per asset unit
            depositFulfillmentRatio = (totalSharesAllocated * 1e18) / totalAssetsProcessed;
            
            emit DepositsServiced(startId, endId, totalAssetsProcessed, depositFulfillmentRatio);
        }
        
        // Only move head past fully serviced/cancelled requests
        while (depositQueueHead < depositQueueTail) {
            DepositRequest storage req = depositQueue[depositQueueHead];
            if (!req.serviced && !req.cancelled) break;
            depositQueueHead++;
        }
    }

    function serviceRedemptions(uint256 maxAmount) external onlyOwner nonReentrant {
        uint256 totalSharesProcessed = 0;
        uint256 totalAssetsAllocated = 0;
        uint256 startId = redeemQueueHead;
        uint256 endId = startId;
        uint256 iterations = 0;
        
        for (uint256 i = startId; i < redeemQueueTail && iterations < MAX_BATCH_SIZE; i++) {
            iterations++;
            RedeemRequest storage request = redeemQueue[i];
            
            if (request.serviced || request.cancelled) continue;
            
            uint256 assetsForShares = _convertToAssets(request.shares, Math.Rounding.Floor);
            
            if (maxAmount > 0 && totalAssetsAllocated + assetsForShares > maxAmount) {
                // Handle partial servicing for remaining capacity
                if (maxAmount > totalAssetsAllocated) {
                    uint256 remainingAssets = maxAmount - totalAssetsAllocated;
                    uint256 sharesToProcessPartial = _convertToShares(remainingAssets, Math.Rounding.Ceil);
                    
                    // Partially service this request
                    request.shares -= sharesToProcessPartial;
                    request.assetsToReturn += remainingAssets;
                    totalPendingAssetsToReturn += remainingAssets;
                    
                    totalSharesProcessed += sharesToProcessPartial;
                    totalAssetsAllocated += remainingAssets;
                    totalPendingRedemptions -= sharesToProcessPartial;
                }
                break;
            }
            
            request.assetsToReturn = assetsForShares;
            request.serviced = true;
            totalPendingAssetsToReturn += assetsForShares;
            
            totalSharesProcessed += request.shares;
            totalAssetsAllocated += assetsForShares;
            totalPendingRedemptions -= request.shares;
            endId = i + 1;
        }
        
        if (totalSharesProcessed > 0) {
            // Burn shares from vault's holdings
            _burn(address(this), totalSharesProcessed);
            lastRedeemServiceTime = block.timestamp;
            
            // Fulfillment ratio: how many assets per share
            redeemFulfillmentRatio = (totalAssetsAllocated * 1e18) / totalSharesProcessed;
            
            emit RedemptionsServiced(startId, endId, totalSharesProcessed, redeemFulfillmentRatio);
        }
        
        // Only move head past fully serviced/cancelled requests
        while (redeemQueueHead < redeemQueueTail) {
            RedeemRequest storage req = redeemQueue[redeemQueueHead];
            if (!req.serviced && !req.cancelled) break;
            redeemQueueHead++;
        }
    }

    function deposit(uint256 requestId) external nonReentrant returns (uint256 shares) {
        DepositRequest storage request = depositQueue[requestId];
        require(request.depositor == msg.sender, "Not owner");
        require(!request.claimed, "Already claimed");
        require(request.serviced || request.sharesToMint > 0, "Not serviced");
        
        shares = request.sharesToMint;
        require(shares > 0, "No shares to claim");
        
        request.claimed = true;
        request.sharesToMint = 0;
        
        // Mint shares to the depositor now (during claim)
        _mint(msg.sender, shares);
        
        // Claim any accumulated incentives
        if (request.incentiveAccrued > 0) {
            _claimIncentives(msg.sender, request.incentiveAccrued);
            request.incentiveAccrued = 0;
        }
        
        emit DepositClaimed(msg.sender, requestId, shares);
    }

    function redeem(uint256 requestId) external nonReentrant returns (uint256 assets) {
        RedeemRequest storage request = redeemQueue[requestId];
        require(request.redeemer == msg.sender, "Not owner");
        require(!request.claimed, "Already claimed");
        require(request.serviced || request.assetsToReturn > 0, "Not serviced");
        require(request.assetsToReturn > 0, "No assets to claim");
        
        assets = request.assetsToReturn;
        request.claimed = true;
        
        // Only decrement totalPendingAssetsToReturn if assets haven't been transferred yet
        // This prevents double-decrementing since it's already decremented during servicing
        if (request.assetsToReturn > 0) {
            totalPendingAssetsToReturn -= assets;
            request.assetsToReturn = 0;
        }
        
        IERC20(asset()).safeTransfer(msg.sender, assets);
        
        emit RedeemClaimed(msg.sender, requestId, assets);
    }

    function _updateIncentives(uint256 requestId) internal {
        DepositRequest storage request = depositQueue[requestId];
        // Stop accruing incentives once shares are allocated (serviced or matched)
        if (request.serviced || request.cancelled || request.sharesToMint > 0) return;
        
        uint256 timeElapsed = block.timestamp - request.lastIncentiveUpdate;
        if (timeElapsed > 0 && incentiveRatePerSecond > 0) {
            // Prevent overflow by checking multiplication
            uint256 rateTimesTime = incentiveRatePerSecond * timeElapsed;
            if (rateTimesTime > 0 && request.assets > 0) {
                // Check if multiplication would overflow
                if (request.assets <= type(uint256).max / rateTimesTime) {
                    uint256 newIncentives = (request.assets * rateTimesTime) / 1e18;
                    // Prevent incentive overflow
                    if (request.incentiveAccrued <= type(uint256).max - newIncentives) {
                        request.incentiveAccrued += newIncentives;
                    }
                }
            }
            request.lastIncentiveUpdate = block.timestamp;
        }
    }

    function _claimIncentives(address user, uint256 amount) internal {
        if (amount > 0 && address(incentiveToken) != address(0)) {
            incentiveToken.safeTransfer(user, amount);
        }
    }

    function setIncentiveRate(uint256 newRate) external onlyOwner {
        incentiveRatePerSecond = newRate;
        emit IncentiveRateUpdated(newRate);
    }

    function getDepositRequest(uint256 requestId) external view returns (DepositRequest memory) {
        return depositQueue[requestId];
    }

    function getRedeemRequest(uint256 requestId) external view returns (RedeemRequest memory) {
        return redeemQueue[requestId];
    }

    function getUserDepositRequests(address user) external view returns (uint256[] memory) {
        return userDepositRequests[user];
    }

    function getUserRedeemRequests(address user) external view returns (uint256[] memory) {
        return userRedeemRequests[user];
    }

    function pendingIncentives(uint256 requestId) external view returns (uint256) {
        DepositRequest memory request = depositQueue[requestId];
        if (request.serviced || request.cancelled) return 0;
        
        uint256 timeElapsed = block.timestamp - request.lastIncentiveUpdate;
        uint256 newIncentives = 0;
        if (timeElapsed > 0 && incentiveRatePerSecond > 0) {
            // Prevent overflow
            uint256 rateTimesTime = incentiveRatePerSecond * timeElapsed;
            if (rateTimesTime > 0 && request.assets > 0) {
                if (request.assets <= type(uint256).max / rateTimesTime) {
                    newIncentives = (request.assets * rateTimesTime) / 1e18;
                }
            }
        }
        // Prevent overflow in addition
        if (request.incentiveAccrued <= type(uint256).max - newIncentives) {
            return request.incentiveAccrued + newIncentives;
        }
        return request.incentiveAccrued;
    }

    function totalAssets() public view virtual override returns (uint256) {
        return IERC20(asset()).balanceOf(address(this)) - totalPendingDeposits - totalPendingAssetsToReturn;
    }
    
    function _convertToSharesWithInit(uint256 assets, Math.Rounding rounding) internal view returns (uint256) {
        uint256 supply = totalSupply();
        if (supply == 0) {
            // Initial conversion rate 1:1
            return assets;
        }
        return _convertToShares(assets, rounding);
    }
}