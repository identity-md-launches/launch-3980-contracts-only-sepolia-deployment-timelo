// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {DropTestBase, TimeLockMerkleDropH08} from "./helpers/DropTestBase.sol";

contract ClaimsTest is DropTestBase {
    event DropClaimed(
        uint8 indexed dropHour,
        uint256 indexed index,
        address indexed claimant,
        bytes32 leaf,
        uint64 claimedAt
    );

    function test_ConstantsAndMetadata() public view {
        assertEq(real.DROP_HOUR(), 8);
        assertEq(real.UNLOCK_AT(), UNLOCK);
        assertEq(real.EXPIRES_AT(), EXPIRY);
        assertEq(real.EXPIRES_AT() - real.UNLOCK_AT(), 86400);
        assertEq(real.MERKLE_ROOT(), ROOT);
        assertEq(real.symbol(), "TLMD08");
        assertEq(real.totalSupply(), 0);
        assertEq(real.owner(), OWNER);
        // The fixture differs from the deployed contract only in the root constant.
        assertEq(drop.DROP_HOUR(), 8);
        assertEq(drop.UNLOCK_AT(), UNLOCK);
        assertEq(drop.EXPIRES_AT(), EXPIRY);
        assertEq(drop.owner(), OWNER);
        assertEq(address(drop).code.length, address(real).code.length);
        _assertUnclaimed(0);
        _assertUnclaimed(type(uint256).max);
    }

    function test_WindowBoundaries() public {
        assertFalse(drop.isWindowOpen());
        vm.warp(UNLOCK);
        assertTrue(drop.isWindowOpen());
        vm.warp(EXPIRY - 1);
        assertTrue(drop.isWindowOpen());
        vm.warp(EXPIRY);
        assertFalse(drop.isWindowOpen());
    }

    function test_RevertOneSecondBeforeUnlock() public {
        vm.expectRevert(TimeLockMerkleDropH08.NotYetUnlocked.selector);
        drop.claim(0, _leafFor(0), _proofFor(0));
        _assertUnclaimed(0);
    }

    function test_ClaimAtUnlockEmitsAllFieldsAndStoresRecord() public {
        vm.warp(UNLOCK);
        vm.expectEmit(true, true, true, true, address(drop));
        emit DropClaimed(8, 0, alice, _leafFor(0), uint64(UNLOCK));
        _claim(0, alice);
        assertTrue(drop.isClaimed(0));
        _assertRecord(0, alice, _leafFor(0), uint64(UNLOCK));
        assertEq(drop.totalSupply(), 0);
    }

    function test_ClaimAtLastValidSecond() public {
        vm.warp(EXPIRY - 1);
        _claim(7, bob);
        assertTrue(drop.isClaimed(7));
        _assertRecord(7, bob, _leafFor(7), uint64(EXPIRY - 1));
    }

    function test_RejectDuplicateAndPreserveFirstRecord() public {
        vm.warp(UNLOCK);
        _claim(7, alice);
        vm.warp(UNLOCK + 10);
        vm.expectRevert(TimeLockMerkleDropH08.AlreadyClaimed.selector);
        _claim(7, bob);
        _assertRecord(7, alice, _leafFor(7), uint64(UNLOCK));
    }

    function test_RevertExactlyAtExpiry() public {
        vm.warp(EXPIRY);
        vm.expectRevert(TimeLockMerkleDropH08.DropExpired.selector);
        drop.claim(0, _leafFor(0), _proofFor(0));
        _assertUnclaimed(0);
    }

    function test_TimeChecksPrecedeDuplicateAndInvalidProof() public {
        vm.warp(UNLOCK);
        _claim(0, alice);
        vm.warp(UNLOCK - 1);
        vm.expectRevert(TimeLockMerkleDropH08.NotYetUnlocked.selector);
        drop.claim(0, bytes32(0), _emptyProof());
        vm.warp(EXPIRY);
        vm.expectRevert(TimeLockMerkleDropH08.DropExpired.selector);
        drop.claim(0, bytes32(0), _emptyProof());
        vm.expectRevert(TimeLockMerkleDropH08.DropExpired.selector);
        drop.claim(1, bytes32(0), _emptyProof());
        _assertRecord(0, alice, _leafFor(0), uint64(UNLOCK));
        _assertUnclaimed(1);
    }

    function test_DuplicatePrecedesInvalidProof() public {
        vm.warp(UNLOCK);
        _claim(0, alice);
        vm.expectRevert(TimeLockMerkleDropH08.AlreadyClaimed.selector);
        drop.claim(0, bytes32(0), _emptyProof());
    }

    function test_InvalidProofDoesNotConsumeIndexOrEmitClaim() public {
        vm.warp(UNLOCK);
        vm.recordLogs();
        vm.expectRevert(TimeLockMerkleDropH08.InvalidProof.selector);
        drop.claim(42, bytes32(0), _emptyProof());
        assertEq(vm.getRecordedLogs().length, 0);
        _assertUnclaimed(42);
        _claim(42, alice);
        _assertRecord(42, alice, _leafFor(42), uint64(UNLOCK));
    }

    function test_NonEmptyInvalidProofRejected() public {
        bytes32[] memory proof = new bytes32[](1);
        proof[0] = keccak256("invalid sibling fixture");
        assertFalse(drop.verifyLeaf(ROOT, proof));
        vm.warp(UNLOCK);
        vm.expectRevert(TimeLockMerkleDropH08.InvalidProof.selector);
        drop.claim(0, ROOT, proof);
        _assertUnclaimed(0);
    }

    function test_VerificationIsIndependentOfWindowAndClaimStatus() public {
        assertTrue(drop.verifyLeaf(_leafFor(0), _proofFor(0)));
        assertFalse(drop.verifyLeaf(bytes32(0), _emptyProof()));
        vm.warp(UNLOCK);
        _claim(0, alice);
        assertTrue(drop.verifyLeaf(_leafFor(0), _proofFor(0)));
        vm.warp(EXPIRY);
        assertTrue(drop.verifyLeaf(_leafFor(0), _proofFor(0)));
        _assertRecord(0, alice, _leafFor(0), uint64(UNLOCK));
    }

    function test_PublicRootWithEmptyProofCannotClaim() public {
        vm.warp(UNLOCK);
        // verifyLeaf() is exactly MerkleProof.verify, which accepts the root itself with no proof ...
        assertTrue(real.verifyLeaf(ROOT, _emptyProof()));
        assertTrue(drop.verifyLeaf(fixtureRoot, _emptyProof()));
        for (uint256 index; index < 8; ++index) {
            // ... but claim() refuses every zero-length proof, on the deployed root and the fixture.
            vm.prank(address(0xBAD));
            vm.expectRevert(TimeLockMerkleDropH08.InvalidProof.selector);
            real.claim(index, ROOT, _emptyProof());
            assertFalse(real.isClaimed(index));
            vm.prank(address(0xBAD));
            vm.expectRevert(TimeLockMerkleDropH08.InvalidProof.selector);
            drop.claim(index, fixtureRoot, _emptyProof());
            _assertUnclaimed(index);
        }
        // The seats remain claimable by genuine proofs.
        _claim(3, alice);
        _assertRecord(3, alice, _leafFor(3), uint64(UNLOCK));
    }

    function testFuzz_EmptyProofNeverClaims(bytes32 leaf, uint256 index, uint256 timestamp) public {
        vm.warp(bound(timestamp, UNLOCK, EXPIRY - 1));
        vm.expectRevert(TimeLockMerkleDropH08.InvalidProof.selector);
        drop.claim(index, leaf, _emptyProof());
        vm.expectRevert(TimeLockMerkleDropH08.InvalidProof.selector);
        real.claim(index, leaf, _emptyProof());
        _assertUnclaimed(index);
    }

    function test_WrongSeatProofRejected() public {
        vm.warp(UNLOCK);
        vm.expectRevert(TimeLockMerkleDropH08.InvalidProof.selector);
        drop.claim(0, _leafFor(1), _proofFor(0));
        bytes32[] memory truncated = new bytes32[](2);
        truncated[0] = _proofFor(5)[0];
        truncated[1] = _proofFor(5)[1];
        vm.expectRevert(TimeLockMerkleDropH08.InvalidProof.selector);
        drop.claim(5, _leafFor(5), truncated);
        _assertUnclaimed(0);
        _assertUnclaimed(5);
    }

    function test_LeafAndProofAreNotBoundToCallerOrIndex() public {
        vm.warp(UNLOCK);
        _claim(0, alice);
        _claim(1, bob);
        // The title's eight seats are not an on-chain index bound in the specified API.
        _claim(8, alice);
        _assertRecord(0, alice, _leafFor(0), uint64(UNLOCK));
        _assertRecord(1, bob, _leafFor(1), uint64(UNLOCK));
        _assertRecord(8, alice, _leafFor(8), uint64(UNLOCK));
    }

    function test_BitmapWordBoundariesAndMaximumIndex() public {
        vm.warp(UNLOCK);
        uint256[8] memory indices = [uint256(0), 1, 254, 255, 256, 257, 511, type(uint256).max];
        for (uint256 i; i < indices.length; ++i) {
            _assertUnclaimed(indices[i]);
            _claim(indices[i], alice);
        }
        for (uint256 i; i < indices.length; ++i) {
            assertTrue(drop.isClaimed(indices[i]));
            _assertRecord(indices[i], alice, _leafFor(indices[i]), uint64(UNLOCK));
            vm.expectRevert(TimeLockMerkleDropH08.AlreadyClaimed.selector);
            _claim(indices[i], bob);
        }
        _assertUnclaimed(2);
        _assertUnclaimed(253);
        _assertUnclaimed(258);
        _assertUnclaimed(510);
        _assertUnclaimed(512);
        _assertUnclaimed(type(uint256).max - 1);
    }

    function test_NoClaimPaymentMintOrProtocolFee() public {
        _fund(2 ether);
        uint256 initialAliceBalance = alice.balance;
        vm.warp(UNLOCK);
        _claim(0, alice);
        assertEq(address(drop).balance, 2 ether);
        assertEq(alice.balance, initialAliceBalance);
        assertEq(drop.totalSupply(), 0);
    }

    function test_ClaimRejectsETHAndUnknownSelectors() public {
        vm.warp(UNLOCK);
        vm.deal(alice, 1 ether);
        vm.prank(alice);
        (bool success,) =
            address(drop).call{value: 1}(abi.encodeCall(drop.claim, (0, _leafFor(0), _proofFor(0))));
        assertFalse(success);
        _assertUnclaimed(0);
        assertEq(address(drop).balance, 0);

        (success,) = address(drop).call(abi.encodeWithSignature("pause()"));
        assertFalse(success);
        (success,) = address(drop).call(abi.encodeWithSignature("transferOwnership(address)", bob));
        assertFalse(success);
        (success,) = address(drop).call(abi.encodeWithSignature("mint(address,uint256)", bob, 1));
        assertFalse(success);
        (success,) = address(drop).call(abi.encodeWithSignature("upgradeToAndCall(address,bytes)", bob, ""));
        assertFalse(success);
    }

    function testFuzz_WindowMatchesHalfOpenInterval(uint256 timestamp) public {
        vm.warp(timestamp);
        assertEq(drop.isWindowOpen(), timestamp >= UNLOCK && timestamp < EXPIRY);
    }

    function testFuzz_AnyTimeBeforeUnlockReverts(uint256 timestamp, uint256 index) public {
        vm.warp(bound(timestamp, 0, UNLOCK - 1));
        vm.expectRevert(TimeLockMerkleDropH08.NotYetUnlocked.selector);
        drop.claim(index, _leafFor(index), _proofFor(index));
        _assertUnclaimed(index);
    }

    function testFuzz_AnyTimeAtOrAfterExpiryReverts(uint256 timestamp, uint256 index) public {
        vm.warp(bound(timestamp, EXPIRY, type(uint256).max));
        vm.expectRevert(TimeLockMerkleDropH08.DropExpired.selector);
        drop.claim(index, _leafFor(index), _proofFor(index));
        _assertUnclaimed(index);
    }

    function testFuzz_ValidClaimRoundTripAndDuplicate(uint256 index, address claimant, uint256 timestamp)
        public
    {
        vm.assume(claimant != address(0));
        timestamp = bound(timestamp, UNLOCK, EXPIRY - 1);
        vm.warp(timestamp);
        _claim(index, claimant);
        assertTrue(drop.isClaimed(index));
        _assertRecord(index, claimant, _leafFor(index), uint64(timestamp));
        vm.expectRevert(TimeLockMerkleDropH08.AlreadyClaimed.selector);
        _claim(index, bob);
        _assertRecord(index, claimant, _leafFor(index), uint64(timestamp));
    }

    function testFuzz_DifferentIndicesNeverAlias(uint256 first, uint256 second) public {
        vm.assume(first != second);
        vm.warp(UNLOCK);
        _claim(first, alice);
        _assertUnclaimed(second);
        _claim(second, bob);
        _assertRecord(first, alice, _leafFor(first), uint64(UNLOCK));
        _assertRecord(second, bob, _leafFor(second), uint64(UNLOCK));
        assertTrue(drop.isClaimed(first));
        assertTrue(drop.isClaimed(second));
    }

    function testFuzz_InvalidLeafWithEmptyProof(bytes32 leaf, uint256 index) public {
        vm.assume(leaf != fixtureRoot);
        vm.warp(UNLOCK);
        assertFalse(drop.verifyLeaf(leaf, _emptyProof()));
        vm.expectRevert(TimeLockMerkleDropH08.InvalidProof.selector);
        drop.claim(index, leaf, _emptyProof());
        _assertUnclaimed(index);
    }

    function testFuzz_VerificationMatchesIndependentSortedHashing(
        bytes32 leaf,
        bytes32[4] memory siblings,
        uint8 lengthSeed
    ) public view {
        uint256 length = bound(lengthSeed, 0, 4);
        bytes32[] memory proof = new bytes32[](length);
        bytes32 computed = leaf;
        for (uint256 i; i < length; ++i) {
            proof[i] = siblings[i];
            computed = computed < siblings[i]
                ? keccak256(abi.encode(computed, siblings[i]))
                : keccak256(abi.encode(siblings[i], computed));
        }
        assertEq(real.verifyLeaf(leaf, proof), computed == ROOT);
        assertEq(drop.verifyLeaf(leaf, proof), computed == fixtureRoot);
    }
}
