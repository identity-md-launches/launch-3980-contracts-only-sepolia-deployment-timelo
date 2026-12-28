// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {MerkleProof} from "@openzeppelin/contracts/utils/cryptography/MerkleProof.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

/// @title TimeLockMerkleDropH08
/// @notice Hour 08 claim registry with a fixed 24-hour window and optional native ETH custody.
/// @dev This is not a token. Proofs establish membership of an opaque leaf only, not the identity
///      of its claimant or its index. All indices are accepted; uniqueness is per index, not per leaf.
contract TimeLockMerkleDropH08 is ReentrancyGuard {
    uint8 public constant DROP_HOUR = 8;
    uint256 public constant UNLOCK_AT = 1798678800;
    uint256 public constant EXPIRES_AT = 1798765200;
    bytes32 public constant MERKLE_ROOT = 0xe1796a0d78a1800f14c2650328d2be5360a8870568778713b231db3f0b2aab44;

    // The requester-supplied launch owner, independent of the factory and transaction origin.
    address private constant OWNER = 0x293a101C65A367263141E0F354f1c6fCD190CEf3;

    struct ClaimRecord {
        address claimant;
        uint64 claimedAt;
        bytes32 leaf;
    }

    mapping(uint256 wordIndex => uint256 claimedBits) private _claimedBitmap;
    mapping(uint256 index => ClaimRecord record) private _claimRecords;

    error NotYetUnlocked();
    error DropExpired();
    error AlreadyClaimed();
    error InvalidProof();
    error Unauthorized();
    error NotYetExpired();
    error InvalidRecipient();
    error SweepFailed();

    event DropClaimed(
        uint8 indexed dropHour,
        uint256 indexed index,
        address indexed claimant,
        bytes32 leaf,
        uint64 claimedAt
    );
    event SweptAfterExpiry(address indexed to, uint256 amount);

    modifier onlyOwner() {
        if (msg.sender != OWNER) revert Unauthorized();
        _;
    }

    /// @dev Zero arguments, nonpayable, and deliberately independent of block.timestamp.
    constructor() {}

    /// @notice Accepts optional ETH; deposits confer no claim rights or right to a refund.
    receive() external payable {}

    function symbol() external pure returns (string memory) {
        return "TLMD08";
    }

    function totalSupply() external pure returns (uint256) {
        return 0;
    }

    /// @notice The fixed owner can only sweep native ETH after expiry; ownership cannot change.
    function owner() external pure returns (address) {
        return OWNER;
    }

    function isWindowOpen() public view returns (bool) {
        return block.timestamp >= UNLOCK_AT && block.timestamp < EXPIRES_AT;
    }

    function isClaimed(uint256 index) public view returns (bool) {
        return (_claimedBitmap[index >> 8] & (uint256(1) << (index & 255))) != 0;
    }

    function claimRecord(uint256 index)
        external
        view
        returns (address claimant, bytes32 leaf, uint64 claimedAt)
    {
        ClaimRecord storage record = _claimRecords[index];
        return (record.claimant, record.leaf, record.claimedAt);
    }

    /// @notice Checks membership regardless of the claim window or claimed status.
    /// @dev Exactly MerkleProof.verify: its empty-proof case accepts leaf == MERKLE_ROOT here, but
    ///      claim() additionally rejects every zero-length proof.
    function verifyLeaf(bytes32 leaf, bytes32[] calldata proof) external pure returns (bool) {
        return MerkleProof.verify(proof, MERKLE_ROOT, leaf);
    }

    /// @notice Records the first caller to claim this index within the window using a valid proof.
    /// @dev Error precedence is time bounds, duplicate index, then proof validity. No ETH is paid out.
    ///      A zero-length proof is rejected: with no hashing step, OpenZeppelin's verify() reduces to
    ///      leaf == MERKLE_ROOT, and the root is public, so it would prove nothing about membership.
    function claim(uint256 index, bytes32 leaf, bytes32[] calldata proof) external {
        if (block.timestamp < UNLOCK_AT) revert NotYetUnlocked();
        if (block.timestamp >= EXPIRES_AT) revert DropExpired();
        if (isClaimed(index)) revert AlreadyClaimed();
        if (proof.length == 0 || !MerkleProof.verify(proof, MERKLE_ROOT, leaf)) revert InvalidProof();

        _claimedBitmap[index >> 8] |= uint256(1) << (index & 255);
        // The fixed claim window is wholly within uint64's range.
        uint64 claimedAt = uint64(block.timestamp);
        _claimRecords[index] = ClaimRecord({claimant: msg.sender, claimedAt: claimedAt, leaf: leaf});

        emit DropClaimed(DROP_HOUR, index, msg.sender, leaf, claimedAt);
    }

    /// @notice Sends all native ETH to the owner's chosen recipient, at or after expiry.
    /// @dev Zero/self recipients are rejected. A refusing recipient reverts the entire sweep;
    ///      the owner can retry with another recipient. A zero-balance sweep is a successful no-op.
    function sweepAfterExpiry(address payable to) external nonReentrant onlyOwner {
        if (block.timestamp < EXPIRES_AT) revert NotYetExpired();
        if (to == address(0) || to == address(this)) revert InvalidRecipient();

        uint256 amount = address(this).balance;
        if (amount != 0) {
            (bool success,) = to.call{value: amount}("");
            if (!success) revert SweepFailed();
        }
        emit SweptAfterExpiry(to, amount);
    }
}
