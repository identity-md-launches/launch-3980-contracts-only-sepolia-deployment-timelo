// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {DropTestBase, TimeLockMerkleDropH08} from "./helpers/DropTestBase.sol";

/// @notice Success and near-miss tests for genuine, non-empty proofs.
/// @dev The leaves behind the production root were not supplied, so no test here shows that a real
///      participant's proof verifies against it. These run the deployed bytecode with only the 32-byte
///      root constant replaced, for trees whose leaves are known.
contract ClaimProofsTest is DropTestBase {
    event DropClaimed(
        uint8 indexed dropHour,
        uint256 indexed index,
        address indexed claimant,
        bytes32 leaf,
        uint64 claimedAt
    );

    // Seat 5 of the fixture tree, computed outside Solidity with `cast keccak`: leaves are
    // keccak(keccak(abi.encode(i, address(0x1000 + i)))) and each parent is keccak(lower || higher).
    bytes32 private constant KNOWN_ROOT = 0x84d55ed113d9e6333803e2e6100c40b3d7d4a64ff67654e8db9a25d716fb23e0;
    bytes32 private constant KNOWN_LEAF = 0x42bc898c80ac07e748a9289725a6a348ee9b107867cc9bdbc1f53ebfe90e92ae;
    // The parent of seats 0 and 1, whose tree has proofs of a single element.
    bytes32 private constant PAIR_ROOT = 0x71dab5f6853db3bcaadaec62cd5c6a9121ad424c69e7a3a9743db0ff7a6f21b7;
    bytes32 private constant PAIR_LEFT = 0x4728b7ae473b38e41b9612a233e3f9a889f42b464d0955ab3fdc3fc7f4871db1;
    bytes32 private constant PAIR_RIGHT = 0xcdd4f9ca3cd0e8f7677ce230b4259ab1b2c6dd7bb7c23500b8938e36ba7131f4;

    function _knownProof() private pure returns (bytes32[] memory proof) {
        proof = new bytes32[](3);
        proof[0] = 0x739fd0f3b52e559a27fee38339c4a564470b192ccda52e5b42027898fa9527cd;
        proof[1] = 0x2ab80c160def676ec31b8855cc4a199144df219baf38922e66f1ed3aaceb62a2;
        proof[2] = 0xca9a86c147457e94417dcf13b056ece3b641159441d2df3aed054dd692c0ae9e;
    }

    /// @dev A new deployment whose root constant is `root` and which is otherwise unchanged.
    function _dropWithRoot(bytes32 root) private returns (TimeLockMerkleDropH08 deployed) {
        deployed = new TimeLockMerkleDropH08();
        bytes memory code = address(deployed).code;
        uint256 replaced;
        for (uint256 offset = 32; offset <= code.length; ++offset) {
            bytes32 word;
            assembly ("memory-safe") {
                word := mload(add(code, offset))
            }
            if (word == ROOT) {
                assembly ("memory-safe") {
                    mstore(add(code, offset), root)
                }
                ++replaced;
            }
        }
        assertGt(replaced, 0, "root constant not found");
        vm.etch(address(deployed), code);
        assertEq(deployed.MERKLE_ROOT(), root);
    }

    function _expectInvalid(TimeLockMerkleDropH08 target, uint256 index, bytes32 leaf, bytes32[] memory proof)
        private
    {
        assertFalse(target.verifyLeaf(leaf, proof));
        vm.expectRevert(TimeLockMerkleDropH08.InvalidProof.selector);
        target.claim(index, leaf, proof);
        assertFalse(target.isClaimed(index));
    }

    function _claimKnown(uint256 timestamp) private {
        TimeLockMerkleDropH08 target = _dropWithRoot(KNOWN_ROOT);
        bytes32[] memory proof = _knownProof();
        vm.warp(timestamp);
        assertTrue(target.verifyLeaf(KNOWN_LEAF, proof));
        vm.expectEmit(true, true, true, true, address(target));
        emit DropClaimed(8, 5, alice, KNOWN_LEAF, uint64(timestamp));
        vm.prank(alice);
        target.claim(5, KNOWN_LEAF, proof);

        vm.prank(bob);
        vm.expectRevert(TimeLockMerkleDropH08.AlreadyClaimed.selector);
        target.claim(5, KNOWN_LEAF, proof);
        (address claimant, bytes32 leaf, uint64 claimedAt) = target.claimRecord(5);
        assertEq(claimant, alice);
        assertEq(leaf, KNOWN_LEAF);
        assertEq(claimedAt, timestamp);
    }

    function test_KnownProofClaimsOnceAtUnlock() public {
        _claimKnown(UNLOCK);
    }

    function test_KnownProofClaimsOnceAtLastSecond() public {
        _claimKnown(EXPIRY - 1);
    }

    /// @dev One hash, once with the leaf below its sibling and once above it.
    function test_SingleSiblingProofClaimsFromEitherSide() public {
        TimeLockMerkleDropH08 target = _dropWithRoot(PAIR_ROOT);
        bytes32[] memory proof = new bytes32[](1);
        vm.warp(UNLOCK);
        proof[0] = PAIR_RIGHT;
        target.claim(0, PAIR_LEFT, proof);
        proof[0] = PAIR_LEFT;
        target.claim(1, PAIR_RIGHT, proof);
        assertTrue(target.isClaimed(0));
        assertTrue(target.isClaimed(1));
        // A leaf is not its own sibling.
        _expectInvalid(target, 2, PAIR_LEFT, proof);
    }

    function test_OneFlippedBitInAnySiblingOrTheLeafIsRejected() public {
        TimeLockMerkleDropH08 target = _dropWithRoot(KNOWN_ROOT);
        vm.warp(UNLOCK);
        for (uint256 i; i < 3; ++i) {
            bytes32[] memory proof = _knownProof();
            proof[i] ^= bytes32(uint256(1));
            _expectInvalid(target, 5, KNOWN_LEAF, proof);
            proof = _knownProof();
            proof[i] ^= bytes32(uint256(1) << 255);
            _expectInvalid(target, 5, KNOWN_LEAF, proof);
        }
        _expectInvalid(target, 5, KNOWN_LEAF ^ bytes32(uint256(1)), _knownProof());
        target.claim(5, KNOWN_LEAF, _knownProof());
        assertTrue(target.isClaimed(5));
    }

    function test_ReorderedAndExtendedProofsAreRejected() public {
        TimeLockMerkleDropH08 target = _dropWithRoot(KNOWN_ROOT);
        vm.warp(UNLOCK);
        bytes32[] memory proof = _knownProof();
        (proof[0], proof[1]) = (proof[1], proof[0]);
        _expectInvalid(target, 5, KNOWN_LEAF, proof);

        bytes32[] memory extended = new bytes32[](4);
        for (uint256 i; i < 3; ++i) {
            extended[i] = _knownProof()[i];
        }
        _expectInvalid(target, 5, KNOWN_LEAF, extended);
        extended[3] = KNOWN_ROOT;
        _expectInvalid(target, 5, KNOWN_LEAF, extended);
    }

    /// @dev A proof for another tree says nothing about the deployed root.
    function test_FixtureProofsAreRejectedByTheDeployedRoot() public {
        vm.warp(UNLOCK);
        _expectInvalid(real, 5, KNOWN_LEAF, _knownProof());
    }

    /// @dev Calldata that promises more siblings than it carries must not reach the verifier.
    function test_TruncatedProofCalldataReverts() public {
        vm.warp(UNLOCK);
        bytes memory data = abi.encodeCall(drop.claim, (5, _leafFor(5), _proofFor(5)));
        assembly ("memory-safe") {
            mstore(data, sub(mload(data), 32))
        }
        (bool success,) = address(drop).call(data);
        assertFalse(success);
        // selector, index, leaf, offset, then a length no calldata can hold.
        data = abi.encodePacked(
            drop.claim.selector, uint256(5), _leafFor(5), uint256(96), type(uint256).max, _leafFor(4)
        );
        (success,) = address(drop).call(data);
        assertFalse(success);
        _assertUnclaimed(5);
    }

    /// @dev Any depth from 1 to 24: the path hashes to a root, claims with it once, and any one-bit
    ///      change to one sibling is refused.
    /// forge-config: default.fuzz.runs = 512
    function testFuzz_AnyDepthClaimsAndRejectsAFlippedSibling(
        bytes32 leaf,
        bytes32 seed,
        uint256 depth,
        uint256 index,
        uint256 timestamp,
        uint256 position,
        uint8 bit
    ) public {
        bytes32[] memory proof = new bytes32[](bound(depth, 1, 24));
        bytes32 root = leaf;
        for (uint256 i; i < proof.length; ++i) {
            proof[i] = keccak256(abi.encode(seed, i));
            root = _hashPair(root, proof[i]);
        }
        TimeLockMerkleDropH08 target = _dropWithRoot(root);
        timestamp = bound(timestamp, UNLOCK, EXPIRY - 1);
        position = bound(position, 0, proof.length - 1);
        vm.warp(timestamp);

        proof[position] ^= bytes32(uint256(1) << bit);
        _expectInvalid(target, index, leaf, proof);
        proof[position] ^= bytes32(uint256(1) << bit);

        assertTrue(target.verifyLeaf(leaf, proof));
        vm.prank(alice);
        target.claim(index, leaf, proof);
        (address claimant, bytes32 stored, uint64 claimedAt) = target.claimRecord(index);
        assertEq(claimant, alice);
        assertEq(stored, leaf);
        assertEq(claimedAt, timestamp);
        vm.expectRevert(TimeLockMerkleDropH08.AlreadyClaimed.selector);
        target.claim(index, leaf, proof);
    }
}
