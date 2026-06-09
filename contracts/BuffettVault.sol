// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "./interfaces/IOpenFourVault.sol";
import "./interfaces/IOpenFourModuleSchema.sol";
import "./interfaces/ITagDescriptor.sol";

/// @title BuffettVault — 巴菲特式AI回购销毁金库
/// @notice AI驱动自动回购销毁。核心理念: 越跌越买，跌越多买越多，全销毁，不持有
contract BuffettVault is IOpenFourVault, IOpenFourModuleSchema, ITagDescriptor {
    struct BuffettConfig {
        address aiOracle;           // AI决策预言机
        uint256 baseBuybackAmount;  // 基础回购金额
        uint256 maxBuybackAmount;   // 最大回购金额
    }

    mapping(address => BuffettConfig) internal _configs;
    mapping(address => uint256) internal _accumulated;
    mapping(address => uint256) internal _totalBurned;
    mapping(address => uint256) internal _lastBuybackTime;
    mapping(address => uint256) internal _consecutiveBuybacks;  // 连续回购次数
    address internal _fourCore;

    modifier onlyCore() { require(msg.sender == _fourCore, "!core"); _; }
    error AlreadyInitialized();

    function init(address token, address fourCore, bytes calldata params, string calldata) external {
        if (address(_fourCore) != address(0)) revert AlreadyInitialized();
        _fourCore = fourCore;
        _configs[token] = abi.decode(params, (BuffettConfig));
    }

    function onBuy(address, uint256, uint256 payment, uint256, bytes calldata) external onlyCore {
        _accumulated[msg.sender] += payment;
    }

    function onSell(address, uint256, uint256 payment, uint256, bytes calldata) external onlyCore {
        _accumulated[msg.sender] += payment;
    }

    function vaultBalance() external view returns (uint256) {
        return _accumulated[msg.sender];
    }

    /// @notice AI决策回购（越跌越买模式）
    /// @param priceDropBps 当前价格跌幅(bps)，跌幅越大回购越多
    function executeBuyback(address token, uint256 priceDropBps) external {
        BuffettConfig storage cfg = _configs[token];
        require(msg.sender == cfg.aiOracle || msg.sender == _fourCore, "!oracle");
        require(priceDropBps > 0, "no drop");

        // 回购金额 = base * (1 + priceDropBps/10000) * (1 + consecutiveCount)
        uint256 multiplier = (10000 + priceDropBps) * (10000 + _consecutiveBuybacks[token] * 1000) / 10000 / 10000;
        uint256 amount = cfg.baseBuybackAmount * multiplier;
        if (amount > cfg.maxBuybackAmount) amount = cfg.maxBuybackAmount;
        if (amount > _accumulated[token]) amount = _accumulated[token];

        _accumulated[token] -= amount;
        _lastBuybackTime[token] = block.timestamp;
        _consecutiveBuybacks[token]++;
        // In production: swap BNB → tokens → burn all
    }

    function recordBurn(address token, uint256 burnAmount) external onlyCore {
        _totalBurned[token] += burnAmount;
        _consecutiveBuybacks[token] = 0; // reset on successful burn
    }

    function getInitParams() external pure returns (bytes memory) {
        return abi.encode(BuffettConfig({aiOracle: address(0), baseBuybackAmount: 0.1 ether, maxBuybackAmount: 10 ether}));
    }

    function moduleEncodeSchema() external pure returns (ModuleEncodeSchema memory) {
        ParamDescriptor[] memory params = new ParamDescriptor[](3);
        params[0] = ParamDescriptor("aiOracle", "AI预言机", "AI决策合约地址", "address", false, bytes32(0), bytes32(0), bytes32(type(uint160).max));
        params[1] = ParamDescriptor("baseBuybackAmount", "基础回购金额(wei)", "最小回购BNB量", "uint256", false, bytes32(uint256(0.1 ether)), bytes32(uint256(0)), bytes32(uint256(100 ether)));
        params[2] = ParamDescriptor("maxBuybackAmount", "最大回购金额(wei)", "单次最大回购BNB量", "uint256", false, bytes32(uint256(10 ether)), bytes32(uint256(0)), bytes32(type(uint256).max));
        return ModuleEncodeSchema(1, "module.vault.buffett", params);
    }

    function descriptor() external pure returns (bytes8 tagId, string memory tag, string memory version) {
        tagId = bytes8(keccak256(bytes("module.vault.buffett")));
        tag = "module.vault.buffett";
        version = "v1.0.0";
    }
}
