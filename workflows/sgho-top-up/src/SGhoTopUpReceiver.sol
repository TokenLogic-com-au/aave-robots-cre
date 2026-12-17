// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {IERC20} from 'openzeppelin-contracts/contracts/token/ERC20/IERC20.sol';
import {IERC4626} from 'openzeppelin-contracts/contracts/interfaces/IERC4626.sol';
import {Math} from 'openzeppelin-contracts/contracts/utils/math/Math.sol';
import {PercentageMath} from 'aave-v3-origin/contracts/protocol/libraries/math/PercentageMath.sol';

import {WorkflowsBase} from 'aave-cre/WorkflowsBase.sol';
import {ISGhoTopUpReceiver} from './ISGhoTopUpReceiver.sol';
import {IsGho, IsGhoSteward} from './IsGhoSteward.sol';

/// @title SGhoTopUpReceiver
/// @author Aave Labs
/// @notice Receives reports from the CRE workflow and tops sGHO up to what it owes plus
/// `bufferDays` of yield, with Collector funds sent through the sGhoSteward.
/// @dev `onReport` is permissioned because it moves Collector funds. The steward enforces the
/// role, one funding per `MINIMUM_FUNDING_DELAY` and its maximum funding amount.
contract SGhoTopUpReceiver is ISGhoTopUpReceiver, WorkflowsBase {
  uint256 internal constant DAYS_PER_YEAR = 365;

  // CRE report metadata: workflow id (32 bytes), workflow name (10), workflow owner (20).
  uint256 internal constant WORKFLOW_ID_END = 32;
  uint256 internal constant AUTHOR_START = 42;
  uint256 internal constant AUTHOR_END = 62;

  /// @inheritdoc ISGhoTopUpReceiver
  uint256 public constant override MAX_BUFFER_DAYS = 7;

  /// @inheritdoc ISGhoTopUpReceiver
  address public immutable override FORWARDER;

  /// @inheritdoc ISGhoTopUpReceiver
  address public immutable override STEWARD;

  /// @inheritdoc ISGhoTopUpReceiver
  address public immutable override SGHO;

  /// @inheritdoc ISGhoTopUpReceiver
  address public immutable override GHO;

  /// @inheritdoc ISGhoTopUpReceiver
  address public immutable override COLLECTOR;

  /// @inheritdoc ISGhoTopUpReceiver
  uint64 public immutable override CHAIN_SELECTOR;

  bytes32 internal _expectedWorkflowId;
  address internal _expectedAuthor;
  uint40 internal _lastSlotTimestamp;
  uint256 internal _bufferDays;
  uint256 internal _minTopUpAmount;
  address internal _fundingAToken;
  address internal _fundingVault;

  /// @param forwarder_ The CRE forwarder allowed to call `onReport`.
  /// @param steward_ The sGhoSteward this robot holds `FUNDING_MANAGER_ROLE` on.
  /// @param chainSelector_ CRE chain selector of this chain.
  /// @param expectedAuthor_ The workflow owner whose reports are accepted.
  /// @param bufferDays_ Days of yield sGHO is topped up with.
  /// @param fundingAToken_ Collector aToken tried after plain GHO, or zero.
  /// @param fundingVault_ Collector vault tried after the aToken, or zero.
  /// @param initialOwner_ The address of the initial owner.
  /// @param initialGuardian_ The address of the initial guardian.
  constructor(
    address forwarder_,
    address steward_,
    uint64 chainSelector_,
    address expectedAuthor_,
    uint256 bufferDays_,
    address fundingAToken_,
    address fundingVault_,
    address initialOwner_,
    address initialGuardian_
  ) WorkflowsBase(initialOwner_, initialGuardian_) {
    require(forwarder_ != address(0) && steward_ != address(0), ZeroAddress());
    require(chainSelector_ != 0, InvalidChainSelector(chainSelector_));

    FORWARDER = forwarder_;
    STEWARD = steward_;
    SGHO = IsGhoSteward(steward_).SGHO();
    GHO = IsGhoSteward(steward_).GHO();
    COLLECTOR = IsGhoSteward(steward_).COLLECTOR();
    CHAIN_SELECTOR = chainSelector_;

    _setExpectedAuthor(expectedAuthor_);
    _setBufferDays(bufferDays_);
    _setFundingSources(fundingAToken_, fundingVault_);
  }

  /// @inheritdoc ISGhoTopUpReceiver
  function setExpectedWorkflowId(bytes32 workflowId) external onlyOwner {
    _expectedWorkflowId = workflowId;
    emit ExpectedWorkflowIdSet(workflowId);
  }

  /// @inheritdoc ISGhoTopUpReceiver
  function setExpectedAuthor(address author) external onlyOwner {
    _setExpectedAuthor(author);
  }

  /// @inheritdoc ISGhoTopUpReceiver
  function setBufferDays(uint256 bufferDays_) external onlyOwner {
    _setBufferDays(bufferDays_);
  }

  /// @inheritdoc ISGhoTopUpReceiver
  function setMinTopUpAmount(uint256 minTopUpAmount_) external onlyOwner {
    _minTopUpAmount = minTopUpAmount_;
    emit MinTopUpAmountSet(minTopUpAmount_);
  }

  /// @inheritdoc ISGhoTopUpReceiver
  function setFundingSources(address aToken, address vault) external onlyOwner {
    _setFundingSources(aToken, vault);
  }

  /// @inheritdoc ISGhoTopUpReceiver
  function getTopUp() external view returns (TopUp memory) {
    return _getTopUp();
  }

  /// @inheritdoc ISGhoTopUpReceiver
  function expectedWorkflowId() external view returns (bytes32) {
    return _expectedWorkflowId;
  }

  /// @inheritdoc ISGhoTopUpReceiver
  function expectedAuthor() external view returns (address) {
    return _expectedAuthor;
  }

  /// @inheritdoc ISGhoTopUpReceiver
  function bufferDays() external view returns (uint256) {
    return _bufferDays;
  }

  /// @inheritdoc ISGhoTopUpReceiver
  function minTopUpAmount() external view returns (uint256) {
    return _minTopUpAmount;
  }

  /// @inheritdoc ISGhoTopUpReceiver
  function fundingAToken() external view returns (address) {
    return _fundingAToken;
  }

  /// @inheritdoc ISGhoTopUpReceiver
  function fundingVault() external view returns (address) {
    return _fundingVault;
  }

  /// @inheritdoc ISGhoTopUpReceiver
  function lastSlotTimestamp() external view returns (uint40) {
    return _lastSlotTimestamp;
  }

  /// @dev The report is built at the finalized block. The pause and the gap are checked again at
  /// execution, and the amount is capped at the gap, so a stale or wrong report cannot overfund.
  function _onReport(bytes calldata metadata, bytes calldata report) internal override {
    require(msg.sender == FORWARDER, InvalidSender(msg.sender));
    _validateMetadata(metadata);

    FundingReport memory funding = abi.decode(report, (FundingReport));
    require(funding.chainSelector == CHAIN_SELECTOR, InvalidChainSelector(funding.chainSelector));
    require(
      funding.slotTimestamp > _lastSlotTimestamp,
      StaleReport(funding.slotTimestamp, _lastSlotTimestamp)
    );

    address source = _sourceOf(funding.fundingType);
    require(
      source != address(0) && funding.fundingAddress == source,
      InvalidFundingSource(funding.fundingType, funding.fundingAddress)
    );

    require(!IsGho(SGHO).paused(), SGhoPaused());
    uint256 amount = Math.min(funding.amount, _gap().amount);
    require(amount != 0, NoGap());

    _lastSlotTimestamp = funding.slotTimestamp;

    if (funding.fundingType == FundingType.GHO) {
      IsGhoSteward(STEWARD).fundSGho(amount);
    } else if (funding.fundingType == FundingType.A_TOKEN) {
      IsGhoSteward(STEWARD).fundSGhoFromAToken(source, amount);
    } else {
      IsGhoSteward(STEWARD).fundSGhoFromVault(source, amount);
    }
  }

  function _checkUpkeep(
    bytes calldata checkData
  ) internal view override returns (bool upkeepNeeded, bytes memory performData) {
    if (checkData.length == 0) return (false, '');
    uint40 slotTimestamp = abi.decode(checkData, (uint40));
    if (slotTimestamp <= _lastSlotTimestamp) return (false, '');

    TopUp memory topUp = _getTopUp();
    if (topUp.status != Status.READY) return (false, '');

    return (
      true,
      abi.encode(
        FundingReport({
          chainSelector: CHAIN_SELECTOR,
          slotTimestamp: slotTimestamp,
          fundingType: topUp.fundingType,
          fundingAddress: topUp.fundingAddress,
          amount: topUp.amount
        })
      )
    );
  }

  function _validateMetadata(bytes calldata metadata) internal view {
    bytes32 workflowId = metadata.length >= WORKFLOW_ID_END
      ? bytes32(metadata[:WORKFLOW_ID_END])
      : bytes32(0);
    require(
      workflowId != bytes32(0) && workflowId == _expectedWorkflowId,
      InvalidWorkflowId(workflowId, _expectedWorkflowId)
    );

    address author = metadata.length >= AUTHOR_END
      ? address(bytes20(metadata[AUTHOR_START:AUTHOR_END]))
      : address(0);
    require(author == _expectedAuthor, InvalidAuthor(author, _expectedAuthor));
  }

  /// @dev The checks run in the order of `Status`; the first that fails is reported.
  function _getTopUp() internal view returns (TopUp memory topUp) {
    topUp = _gap();
    IsGhoSteward steward = IsGhoSteward(STEWARD);

    if (IsGho(SGHO).paused()) {
      topUp.status = Status.PAUSED;
    } else if (topUp.amount <= _minTopUpAmount) {
      topUp.status = Status.NO_GAP;
    } else if (
      block.timestamp < steward.getLastFundingTimestamp() + steward.MINIMUM_FUNDING_DELAY()
    ) {
      topUp.status = Status.FUNDING_DELAY;
    } else if (topUp.amount > steward.getMaxFundingAmount()) {
      topUp.status = Status.ABOVE_MAX_FUNDING;
    } else {
      bool covered;
      (covered, topUp.fundingType, topUp.fundingAddress) = _pickSource(topUp.amount);
      if (!covered) topUp.status = Status.INSUFFICIENT_FUNDS;
    }
  }

  /// @dev `amount = max(0, totalAssets + buffer - ghoBalance)`, with
  /// `buffer = totalAssets * targetRate / 10_000 * bufferDays / 365`.
  function _gap() internal view returns (TopUp memory topUp) {
    topUp.totalAssets = IsGho(SGHO).totalAssets();
    topUp.ghoBalance = IERC20(GHO).balanceOf(SGHO);
    topUp.targetRate = IsGho(SGHO).targetRate();
    topUp.buffer =
      (topUp.totalAssets * topUp.targetRate * _bufferDays) /
      (PercentageMath.PERCENTAGE_FACTOR * DAYS_PER_YEAR);

    uint256 target = topUp.totalAssets + topUp.buffer;
    if (target > topUp.ghoBalance) topUp.amount = target - topUp.ghoBalance;
  }

  /// @dev The first source that covers the whole amount: plain GHO, the aToken, then the vault.
  /// The aToken also needs the pool to hold the GHO to withdraw.
  function _pickSource(uint256 amount) internal view returns (bool, FundingType, address) {
    if (IERC20(GHO).balanceOf(COLLECTOR) >= amount) return (true, FundingType.GHO, GHO);

    address aToken = _fundingAToken;
    if (
      aToken != address(0) &&
      Math.min(IERC20(aToken).balanceOf(COLLECTOR), IERC20(GHO).balanceOf(aToken)) >= amount
    ) {
      return (true, FundingType.A_TOKEN, aToken);
    }

    address vault = _fundingVault;
    if (vault != address(0) && IERC4626(vault).maxWithdraw(COLLECTOR) >= amount) {
      return (true, FundingType.VAULT, vault);
    }

    return (false, FundingType.GHO, address(0));
  }

  function _sourceOf(FundingType fundingType) internal view returns (address) {
    if (fundingType == FundingType.GHO) return GHO;
    if (fundingType == FundingType.A_TOKEN) return _fundingAToken;
    return _fundingVault;
  }

  function _setExpectedAuthor(address author) internal {
    require(author != address(0), ZeroAddress());
    _expectedAuthor = author;
    emit ExpectedAuthorSet(author);
  }

  function _setBufferDays(uint256 bufferDays_) internal {
    require(bufferDays_ <= MAX_BUFFER_DAYS, InvalidBufferDays(bufferDays_));
    _bufferDays = bufferDays_;
    emit BufferDaysSet(bufferDays_);
  }

  function _setFundingSources(address aToken, address vault) internal {
    _fundingAToken = aToken;
    _fundingVault = vault;
    emit FundingSourcesSet(aToken, vault);
  }
}
