// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {DropTestBase, TimeLockMerkleDropH08} from "./helpers/DropTestBase.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

contract RejectingReceiver {
    receive() external payable {
        revert("recipient refuses ETH");
    }
}

contract RecordingReceiver {
    uint256 public totalReceived;
    uint256 public calls;

    receive() external payable {
        totalReceived += msg.value;
        ++calls;
    }
}

/// @dev Test-only code installed at the fixed owner with vm.etch to exercise an authorized callback.
contract ReentrantOwnerReceiver {
    TimeLockMerkleDropH08 public drop;
    bytes4 public callbackFailure;
    uint256 public callbacks;

    function configure(TimeLockMerkleDropH08 target) external {
        drop = target;
    }

    receive() external payable {
        ++callbacks;
        (bool success, bytes memory result) =
            address(drop).call(abi.encodeCall(drop.sweepAfterExpiry, (payable(address(this)))));
        require(!success && result.length == 4, "expected guarded callback to revert");
        callbackFailure = bytes4(result);
    }
}

contract SweepTest is DropTestBase {
    event SweptAfterExpiry(address indexed to, uint256 amount);

    function test_OnlyOwnerMaySweepEvenAtExpiry() public {
        _fund(1 ether);
        vm.warp(EXPIRY);
        vm.prank(alice);
        vm.expectRevert(TimeLockMerkleDropH08.Unauthorized.selector);
        drop.sweepAfterExpiry(payable(alice));
        assertEq(address(drop).balance, 1 ether);
    }

    function test_TransactionOriginCannotAuthorizeSweep() public {
        _fund(1 ether);
        vm.warp(EXPIRY);
        vm.prank(alice, OWNER);
        vm.expectRevert(TimeLockMerkleDropH08.Unauthorized.selector);
        drop.sweepAfterExpiry(payable(alice));
        assertEq(address(drop).balance, 1 ether);
    }

    function test_SweepForbiddenBeforeUnlockAndDuringWindow() public {
        _fund(1 ether);
        uint256[3] memory timestamps = [UNLOCK - 1, UNLOCK, EXPIRY - 1];
        for (uint256 i; i < timestamps.length; ++i) {
            vm.warp(timestamps[i]);
            vm.prank(OWNER);
            vm.expectRevert(TimeLockMerkleDropH08.NotYetExpired.selector);
            drop.sweepAfterExpiry(payable(bob));
            assertEq(address(drop).balance, 1 ether);
        }
    }

    function test_AtExpiryClaimsCloseAndOwnerCanSweepEntireBalance() public {
        _fund(3 ether);
        vm.warp(EXPIRY);
        vm.expectRevert(TimeLockMerkleDropH08.DropExpired.selector);
        drop.claim(0, _leafFor(0), _proofFor(0));

        uint256 previousBalance = bob.balance;
        vm.expectEmit(true, false, false, true, address(drop));
        emit SweptAfterExpiry(bob, 3 ether);
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(bob));
        assertEq(bob.balance, previousBalance + 3 ether);
        assertEq(address(drop).balance, 0);
        assertEq(drop.totalSupply(), 0);
    }

    function test_SweepDoesNotAlterClaimRecords() public {
        vm.warp(UNLOCK);
        _claim(255, alice);
        _fund(1 ether);
        vm.warp(EXPIRY);
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(bob));
        assertTrue(drop.isClaimed(255));
        _assertRecord(255, alice, _leafFor(255), uint64(UNLOCK));
        assertTrue(drop.verifyLeaf(_leafFor(255), _proofFor(255)));
    }

    function test_SweepRejectsZeroAndSelfRecipients() public {
        _fund(1 ether);
        vm.warp(EXPIRY);
        vm.startPrank(OWNER);
        vm.expectRevert(TimeLockMerkleDropH08.InvalidRecipient.selector);
        drop.sweepAfterExpiry(payable(address(0)));
        vm.expectRevert(TimeLockMerkleDropH08.InvalidRecipient.selector);
        drop.sweepAfterExpiry(payable(address(drop)));
        vm.stopPrank();
        assertEq(address(drop).balance, 1 ether);
    }

    function test_SweepFailureIsAtomicAndOwnerCanRetry() public {
        RejectingReceiver receiver = new RejectingReceiver();
        _fund(5 ether);
        vm.warp(EXPIRY);
        vm.recordLogs();
        vm.prank(OWNER);
        vm.expectRevert(TimeLockMerkleDropH08.SweepFailed.selector);
        drop.sweepAfterExpiry(payable(address(receiver)));
        assertEq(vm.getRecordedLogs().length, 0);
        assertEq(address(drop).balance, 5 ether);
        assertEq(address(receiver).balance, 0);

        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(bob));
        assertEq(address(drop).balance, 0);
        assertEq(bob.balance, 5 ether);
    }

    function test_SweepSupportsReceiverWithStorageWrites() public {
        RecordingReceiver receiver = new RecordingReceiver();
        _fund(2 ether);
        vm.warp(EXPIRY);
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(address(receiver)));
        assertEq(receiver.totalReceived(), 2 ether);
        assertEq(receiver.calls(), 1);
        assertEq(address(drop).balance, 0);
    }

    function test_EmptyBalanceSweepIsNoOpWithoutReceiverCallback() public {
        RejectingReceiver receiver = new RejectingReceiver();
        vm.warp(EXPIRY);
        vm.expectEmit(true, false, false, true, address(drop));
        emit SweptAfterExpiry(address(receiver), 0);
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(address(receiver)));
        assertEq(address(drop).balance, 0);
    }

    function test_LateDepositsCanBeSweptAgain() public {
        vm.warp(EXPIRY);
        _fund(1 ether);
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(bob));
        vm.warp(EXPIRY + 1 days);
        _fund(2 ether);
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(bob));
        assertEq(bob.balance, 3 ether);
        assertEq(address(drop).balance, 0);
    }

    function test_ForcedBalanceCanBeSweptWithoutDepositAccounting() public {
        // Simulates forced ETH without using SELFDESTRUCT anywhere in this project.
        vm.deal(address(drop), 4 ether);
        vm.warp(EXPIRY);
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(bob));
        assertEq(address(drop).balance, 0);
        assertEq(bob.balance, 4 ether);
    }

    function test_ReentrancyGuardBlocksEvenAuthorizedOwnerCallback() public {
        ReentrantOwnerReceiver implementation = new ReentrantOwnerReceiver();
        vm.etch(OWNER, address(implementation).code);
        ReentrantOwnerReceiver receiver = ReentrantOwnerReceiver(payable(OWNER));
        receiver.configure(drop);
        _fund(1 ether);
        vm.warp(EXPIRY);
        uint256 ownerBalance = OWNER.balance;
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(OWNER));
        assertEq(receiver.callbackFailure(), ReentrancyGuard.ReentrancyGuardReentrantCall.selector);
        assertEq(receiver.callbacks(), 1);
        assertEq(OWNER.balance, ownerBalance + 1 ether);
        assertEq(address(drop).balance, 0);

        // The guard resets after the outer call; later normal sweeps remain available.
        _fund(2 ether);
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(bob));
        assertEq(bob.balance, 2 ether);
        assertEq(address(drop).balance, 0);
    }

    function testFuzz_UnauthorizedSweepAlwaysReverts(address caller, uint256 timestamp) public {
        vm.assume(caller != OWNER);
        vm.warp(timestamp);
        vm.prank(caller);
        vm.expectRevert(TimeLockMerkleDropH08.Unauthorized.selector);
        drop.sweepAfterExpiry(payable(bob));
    }

    function testFuzz_OwnerCannotSweepAtAnyTimeBeforeExpiry(uint256 timestamp, uint128 amount) public {
        vm.warp(bound(timestamp, 0, EXPIRY - 1));
        _fund(amount);
        vm.prank(OWNER);
        vm.expectRevert(TimeLockMerkleDropH08.NotYetExpired.selector);
        drop.sweepAfterExpiry(payable(bob));
        assertEq(address(drop).balance, amount);
    }

    function testFuzz_SweepConservesFullBalanceAfterExpiry(uint256 timestamp, uint128 amount) public {
        vm.warp(bound(timestamp, EXPIRY, type(uint256).max));
        _fund(amount);
        uint256 previousBalance = bob.balance;
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(bob));
        assertEq(address(drop).balance, 0);
        assertEq(bob.balance - previousBalance, amount);
    }
}
