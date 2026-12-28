// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {TimeLockMerkleDropH08} from "../../src/TimeLockMerkleDropH08.sol";

/// @dev `real` is the contract exactly as deployed. `drop` is the same runtime bytecode with only the
///      32-byte MERKLE_ROOT constant replaced (vm.etch) by the root of a known 8-leaf test tree, because
///      the production tree's leaves are not part of this repository. Every claim test runs on `drop`
///      with genuine, non-empty proofs.
abstract contract DropTestBase is Test {
    uint256 internal constant UNLOCK = 1798678800;
    uint256 internal constant EXPIRY = 1798765200;
    bytes32 internal constant ROOT = 0xe1796a0d78a1800f14c2650328d2be5360a8870568778713b231db3f0b2aab44;
    address internal constant OWNER = 0x293a101C65A367263141E0F354f1c6fCD190CEf3;

    TimeLockMerkleDropH08 internal real;
    TimeLockMerkleDropH08 internal drop;
    address internal alice;
    address internal bob;

    bytes32[8] internal leaves;
    bytes32[4] internal level1;
    bytes32[2] internal level2;
    bytes32 internal fixtureRoot;

    function setUp() public virtual {
        vm.warp(UNLOCK - 1);
        real = new TimeLockMerkleDropH08();
        drop = new TimeLockMerkleDropH08();
        alice = makeAddr("alice");
        bob = makeAddr("bob");
        _buildFixture();
        _installFixtureRoot();
    }

    function _hashPair(bytes32 a, bytes32 b) internal pure returns (bytes32) {
        return a < b ? keccak256(abi.encode(a, b)) : keccak256(abi.encode(b, a));
    }

    function _buildFixture() private {
        for (uint256 i; i < 8; ++i) {
            leaves[i] = keccak256(bytes.concat(keccak256(abi.encode(i, address(uint160(0x1000 + i))))));
        }
        for (uint256 i; i < 4; ++i) {
            level1[i] = _hashPair(leaves[2 * i], leaves[2 * i + 1]);
        }
        level2[0] = _hashPair(level1[0], level1[1]);
        level2[1] = _hashPair(level1[2], level1[3]);
        fixtureRoot = _hashPair(level2[0], level2[1]);
    }

    function _installFixtureRoot() private {
        bytes memory code = address(drop).code;
        uint256 replaced;
        for (uint256 i; i + 32 <= code.length; ++i) {
            bytes32 word;
            assembly {
                word := mload(add(add(code, 32), i))
            }
            if (word == ROOT) {
                bytes32 replacement = fixtureRoot;
                assembly {
                    mstore(add(add(code, 32), i), replacement)
                }
                ++replaced;
                i += 31;
            }
        }
        require(replaced != 0, "root constant not found in runtime code");
        vm.etch(address(drop), code);
        require(drop.MERKLE_ROOT() == fixtureRoot, "fixture root not installed");
    }

    /// @dev Fixture seat for an index; indices beyond the eight seats reuse seat index % 8.
    function _leafFor(uint256 index) internal view returns (bytes32) {
        return leaves[index % 8];
    }

    function _proofFor(uint256 index) internal view returns (bytes32[] memory proof) {
        uint256 seat = index % 8;
        proof = new bytes32[](3);
        proof[0] = leaves[seat ^ 1];
        proof[1] = level1[(seat >> 1) ^ 1];
        proof[2] = level2[(seat >> 2) ^ 1];
    }

    function _emptyProof() internal pure returns (bytes32[] memory) {
        return new bytes32[](0);
    }

    function _claim(uint256 index, address claimant) internal {
        vm.prank(claimant);
        drop.claim(index, _leafFor(index), _proofFor(index));
    }

    function _assertRecord(uint256 index, address claimant, bytes32 leaf, uint64 claimedAt) internal view {
        (address actualClaimant, bytes32 actualLeaf, uint64 actualTime) = drop.claimRecord(index);
        assertEq(actualClaimant, claimant);
        assertEq(actualLeaf, leaf);
        assertEq(actualTime, claimedAt);
    }

    function _assertUnclaimed(uint256 index) internal view {
        assertFalse(drop.isClaimed(index));
        _assertRecord(index, address(0), bytes32(0), 0);
    }

    function _fund(uint256 amount) internal {
        vm.deal(alice, amount);
        vm.prank(alice);
        (bool success,) = address(drop).call{value: amount}("");
        assertTrue(success);
    }
}
