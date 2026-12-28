// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {TimeLockMerkleDropH08} from "../../src/TimeLockMerkleDropH08.sol";

abstract contract DropTestBase is Test {
    uint256 internal constant UNLOCK = 1798678800;
    uint256 internal constant EXPIRY = 1798765200;
    bytes32 internal constant ROOT = 0xe1796a0d78a1800f14c2650328d2be5360a8870568778713b231db3f0b2aab44;
    address internal constant OWNER = 0x293a101C65A367263141E0F354f1c6fCD190CEf3;

    TimeLockMerkleDropH08 internal drop;
    address internal alice;
    address internal bob;

    function setUp() public virtual {
        vm.warp(UNLOCK - 1);
        drop = new TimeLockMerkleDropH08();
        alice = makeAddr("alice");
        bob = makeAddr("bob");
    }

    // This is the documented, standard OZ empty-proof case, not a supplied participant fixture.
    function _emptyProof() internal pure returns (bytes32[] memory) {
        return new bytes32[](0);
    }

    function _claim(uint256 index, address claimant) internal {
        vm.prank(claimant);
        drop.claim(index, ROOT, _emptyProof());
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
