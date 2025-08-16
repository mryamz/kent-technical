// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "@openzeppelin/contracts/token/ERC20/extensions/ERC4626.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/Pausable.sol";
import "@openzeppelin/contracts/utils/math/Math.sol";


contract TestVault is ERC4626, ReentrancyGuard, Ownable, Pausable {
    using SafeERC20 for IERC20;

    // Events
    event StrategyUpdated(address indexed newStrategy);
    event PerformanceFeeUpdated(uint256 newFee);
    event FeeRecipientUpdated(address indexed newRecipient);
    
    // State variables
    uint256 public constant MAX_PERFORMANCE_FEE = 1000; // 10%
    uint256 public performanceFee = 100; // 1% 
    address public feeRecipient;
    address public strategy;
    
    /**
     * @dev Constructor
     * @param _asset The underlying asset token
     * @param _name The name of the vault token
     * @param _symbol The symbol of the vault token
     */
    constructor(
        IERC20 _asset,
        string memory _name,
        string memory _symbol
    ) ERC4626(_asset) ERC20(_name, _symbol) Ownable(msg.sender) {
        feeRecipient = msg.sender;
    }

    // ============ Core ERC4626 Overrides ============

    /**
     * @dev Hook that is called before any deposit
     */
    function _deposit(
        address caller,
        address receiver,
        uint256 assets,
        uint256 shares
    ) internal virtual override whenNotPaused {
        super._deposit(caller, receiver, assets, shares);
    }

    /**
     * @dev Hook that is called before any withdrawal
     */
    function _withdraw(
        address caller,
        address receiver,
        address owner,
        uint256 assets,
        uint256 shares
    ) internal virtual override whenNotPaused {
        super._withdraw(caller, receiver, owner, assets, shares);
    }

    /**
     * @dev Total assets managed by the vault
     */
    function totalAssets() public view virtual override returns (uint256) {
        return IERC20(asset()).balanceOf(address(this));
    }

    /**
     * @dev Maximum deposit amount
     */
    function maxDeposit(address) public view virtual override returns (uint256) {
        return type(uint256).max;
    }

    /**
     * @dev Maximum mint amount
     */
    function maxMint(address) public view virtual override returns (uint256) {
        return type(uint256).max;
    }

    /**
     * @dev Maximum withdraw amount for an owner
     */
    function maxWithdraw(address owner) public view virtual override returns (uint256) {
        return _convertToAssets(balanceOf(owner), Math.Rounding.Floor);
    }

    /**
     * @dev Maximum redeem amount for an owner
     */
    function maxRedeem(address owner) public view virtual override returns (uint256) {
        return balanceOf(owner);
    }

    // ============ Strategy Management ============

    /**
     * @dev Set the strategy address
     */
    function setStrategy(address _strategy) external onlyOwner {
        strategy = _strategy;
        emit StrategyUpdated(_strategy);
    }

    /**
     * @dev Deposit assets to strategy
     */
    function depositToStrategy(uint256 amount) external onlyOwner {
        require(strategy != address(0), "Strategy not set");
        IERC20(asset()).safeTransfer(strategy, amount);
    }

    /**
     * @dev Withdraw assets from strategy
     */
    function withdrawFromStrategy(uint256 amount) external onlyOwner {
        require(strategy != address(0), "Strategy not set");
        IERC20(asset()).safeTransferFrom(strategy, address(this), amount);
    }

    // ============ Fee Management ============

    /**
     * @dev Set performance fee (in basis points)
     */
    function setPerformanceFee(uint256 _fee) external onlyOwner {
        require(_fee <= MAX_PERFORMANCE_FEE, "Fee too high");
        performanceFee = _fee;
        emit PerformanceFeeUpdated(_fee);
    }

    /**
     * @dev Set fee recipient
     */
    function setFeeRecipient(address _recipient) external onlyOwner {
        require(_recipient != address(0), "Invalid recipient");
        feeRecipient = _recipient;
        emit FeeRecipientUpdated(_recipient);
    }

    /**
     * @dev Harvest and distribute fees
     */
    function harvest() external {
        uint256 totalBalance = totalAssets();
        uint256 totalShares = totalSupply();
        
        if (totalShares == 0) return;
        
        // Calculate profit (simplified - in production would track high water mark)
        uint256 shareValue = (totalBalance * 1e18) / totalShares;
        
        // This is a simplified fee calculation
        // In production, you'd track profits more accurately
        if (performanceFee > 0 && feeRecipient != address(0)) {
            uint256 feeShares = (totalShares * performanceFee) / 10000;
            if (feeShares > 0) {
                _mint(feeRecipient, feeShares);
            }
        }
    }

    // ============ Admin Functions ============

    /**
     * @dev Pause the vault
     */
    function pause() external onlyOwner {
        _pause();
    }

    /**
     * @dev Unpause the vault
     */
    function unpause() external onlyOwner {
        _unpause();
    }

    /**
     * @dev Emergency withdraw tokens
     */
    function emergencyWithdraw(
        address token,
        address to,
        uint256 amount
    ) external onlyOwner {
        require(to != address(0), "Invalid recipient");
        if (token == address(0)) {
            // Withdraw ETH
            (bool success, ) = to.call{value: amount}("");
            require(success, "ETH transfer failed");
        } else {
            // Withdraw ERC20
            IERC20(token).safeTransfer(to, amount);
        }
    }

    /**
     * @dev Receive ETH
     */
    receive() external payable {}
}