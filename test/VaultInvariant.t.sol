// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {DropTestBase, TimeLockMerkleDropH08} from "./helpers/DropTestBase.sol";

contract RefusingRecipient {
    receive() external payable {
        revert("no thanks");
    }
}

/// @dev Sends half of every sweep straight back, so ETH arrives in the vault while it is being swept.
contract BouncingRecipient {
    receive() external payable {
        (bool success,) = msg.sender.call{value: msg.value / 2}("");
        require(success, "vault refused a deposit");
    }
}

/// @dev Drives the vault with random callers, seats, proofs, recipients and clock steps. Every action
///      states what the brief says must happen and records the first disagreement in `violation`:
///      a revert inside a handler is discarded by the invariant runner, a recorded string is not.
contract VaultHandler is Test {
    uint256 internal constant UNLOCK = 1798678800;
    uint256 internal constant EXPIRY = 1798765200;
    address internal constant OWNER = 0x293a101C65A367263141E0F354f1c6fCD190CEf3;

    struct Expected {
        address claimant;
        bytes32 leaf;
        uint256 claimedAt;
    }

    TimeLockMerkleDropH08 public immutable drop;
    bytes32[8] internal leaves;
    bytes32[][8] internal proofs;
    uint256[] public indices;
    address[4] internal actors;
    address payable[5] internal recipients;

    uint256 public time;
    uint256 public depositedOrForced;
    uint256 public paidOut;
    uint256 public claims;
    uint256 public refusedClaims;
    uint256 public sweeps;
    uint256 public refusedSweeps;
    string public violation;
    mapping(uint256 index => Expected record) public expected;

    constructor(TimeLockMerkleDropH08 drop_, bytes32[8] memory leaves_, bytes32[][8] memory proofs_) {
        drop = drop_;
        time = UNLOCK - 6 hours;
        for (uint256 i; i < 8; ++i) {
            leaves[i] = leaves_[i];
            proofs[i] = proofs_[i];
            indices.push(i);
        }
        indices.push(254);
        indices.push(255);
        indices.push(256);
        indices.push(257);
        indices.push(type(uint256).max);
        actors = [OWNER, makeAddr("actor one"), makeAddr("actor two"), makeAddr("actor three")];
        recipients = [
            payable(makeAddr("plain recipient")),
            payable(address(new BouncingRecipient())),
            payable(address(new RefusingRecipient())),
            payable(address(0)),
            payable(address(drop_))
        ];
    }

    function indexCount() external view returns (uint256) {
        return indices.length;
    }

    /// @dev Moves forward only: either to the next second where behaviour changes or by up to 3 hours.
    function advance(uint256 seed, bool toBoundary) external {
        if (toBoundary) {
            uint256[4] memory edges = [UNLOCK - 1, UNLOCK, EXPIRY - 1, EXPIRY];
            for (uint256 i; i < 4; ++i) {
                if (time < edges[i]) {
                    time = edges[i];
                    break;
                }
            }
        } else {
            time += bound(seed, 0, 3 hours);
        }
        vm.warp(time);
    }

    function claim(uint256 actorSeed, uint256 indexSeed, uint256 seat, uint256 corruption) external {
        vm.warp(time);
        uint256 index = indices[indexSeed % indices.length];
        seat %= 8;
        bytes32 leaf = leaves[seat];
        bytes32[] memory proof = proofs[seat];
        // A quarter of the attempts are not proofs of membership.
        bool genuine = corruption % 4 != 0;
        if (!genuine) {
            uint256 kind = (corruption / 4) % 3;
            if (kind == 0) proof[(corruption / 12) % 3] ^= bytes32(uint256(1) << ((corruption / 36) % 256));
            else if (kind == 1) leaf = ~leaf;
            else proof = new bytes32[](0);
        }

        bytes4 refusal;
        if (time < UNLOCK) {
            refusal = TimeLockMerkleDropH08.NotYetUnlocked.selector;
        } else if (time >= EXPIRY) {
            refusal = TimeLockMerkleDropH08.DropExpired.selector;
        } else if (expected[index].claimant != address(0)) {
            refusal = TimeLockMerkleDropH08.AlreadyClaimed.selector;
        } else if (!genuine) {
            refusal = TimeLockMerkleDropH08.InvalidProof.selector;
        }

        address actor = actors[actorSeed % 4];
        vm.prank(actor);
        (bool success, bytes memory result) =
            address(drop).call(abi.encodeCall(drop.claim, (index, leaf, proof)));
        _judge("claim", success, result, refusal);
        if (success) {
            ++claims;
            // The first record is the one that has to last.
            if (expected[index].claimant == address(0)) expected[index] = Expected(actor, leaf, time);
        } else {
            ++refusedClaims;
        }
    }

    function deposit(uint256 actorSeed, uint96 amount, bool forced) external {
        vm.warp(time);
        depositedOrForced += amount;
        if (forced) {
            vm.deal(address(drop), address(drop).balance + amount);
            return;
        }
        address actor = actors[actorSeed % 4];
        vm.deal(actor, amount);
        vm.prank(actor);
        (bool success,) = address(drop).call{value: amount}("");
        if (!success) _violate("a plain deposit was refused");
    }

    function sweep(uint256 actorSeed, uint256 recipientSeed) external {
        vm.warp(time);
        // Half the attempts come from the owner.
        address actor = actorSeed % 2 == 0 ? OWNER : actors[1 + (actorSeed / 2) % 3];
        address payable to = recipients[recipientSeed % 5];
        uint256 held = address(drop).balance;
        uint256 before = to.balance;

        bytes4 refusal;
        if (actor != OWNER) {
            refusal = TimeLockMerkleDropH08.Unauthorized.selector;
        } else if (time < EXPIRY) {
            refusal = TimeLockMerkleDropH08.NotYetExpired.selector;
        } else if (to == address(0) || to == address(drop)) {
            refusal = TimeLockMerkleDropH08.InvalidRecipient.selector;
        } else if (to == recipients[2] && held != 0) {
            refusal = TimeLockMerkleDropH08.SweepFailed.selector;
        }

        vm.prank(actor);
        (bool success, bytes memory result) = address(drop).call(abi.encodeCall(drop.sweepAfterExpiry, (to)));
        _judge("sweep", success, result, refusal);
        if (success) {
            ++sweeps;
            // What the recipient kept: the bouncing one gives half back.
            paidOut += to.balance - before;
            uint256 bounced = to == recipients[1] ? held / 2 : 0;
            if (to.balance - before != held - bounced) _violate("a sweep did not pay the whole balance");
        } else {
            ++refusedSweeps;
            if (address(drop).balance != held) _violate("a refused sweep moved ETH");
        }
    }

    function _judge(string memory what, bool success, bytes memory result, bytes4 refusal) private {
        if (success != (refusal == bytes4(0))) {
            _violate(
                string.concat(what, success ? " succeeded but had to revert" : " reverted but was valid")
            );
        } else if (!success && (result.length != 4 || bytes4(result) != refusal)) {
            _violate(string.concat(what, " reverted with the wrong error"));
        }
    }

    function _violate(string memory what) private {
        if (bytes(violation).length == 0) violation = what;
    }
}

contract VaultInvariantTest is DropTestBase {
    VaultHandler internal handler;

    function setUp() public override {
        super.setUp();
        bytes32[][8] memory proofs;
        for (uint256 i; i < 8; ++i) {
            proofs[i] = _proofFor(i);
        }
        handler = new VaultHandler(drop, leaves, proofs);
        bytes4[] memory selectors = new bytes4[](5);
        selectors[0] = VaultHandler.advance.selector;
        selectors[1] = VaultHandler.claim.selector;
        selectors[2] = VaultHandler.claim.selector;
        selectors[3] = VaultHandler.deposit.selector;
        selectors[4] = VaultHandler.sweep.selector;
        targetSelector(FuzzSelector({addr: address(handler), selectors: selectors}));
        targetContract(address(handler));
    }

    /// @dev Each call was accepted or refused, with the named error, as the brief requires.
    /// forge-config: default.invariant.runs = 256
    /// forge-config: default.invariant.depth = 150
    function invariant_EveryCallEndsAsSpecified() public view {
        assertEq(handler.violation(), "");
    }

    /// @dev The vault holds what came in less what sweeps paid out, and paid nothing before expiry.
    /// forge-config: default.invariant.runs = 256
    /// forge-config: default.invariant.depth = 150
    function invariant_BalanceIsDepositsLessSweeps() public view {
        assertEq(address(drop).balance, handler.depositedOrForced() - handler.paidOut());
        if (handler.time() < EXPIRY) assertEq(handler.paidOut(), 0);
    }

    /// @dev First records last for ever, unclaimed indices stay empty and bitmap and records agree.
    /// forge-config: default.invariant.runs = 256
    /// forge-config: default.invariant.depth = 150
    function invariant_RecordsAreFirstClaimsAndPermanent() public view {
        uint256 claimed;
        for (uint256 i; i < handler.indexCount(); ++i) {
            uint256 index = handler.indices(i);
            (address claimant, bytes32 leaf, uint256 claimedAt) = handler.expected(index);
            _assertRecord(index, claimant, leaf, uint64(claimedAt));
            assertEq(drop.isClaimed(index), claimant != address(0));
            if (claimant != address(0)) {
                ++claimed;
                assertGe(claimedAt, UNLOCK);
                assertLt(claimedAt, EXPIRY);
            }
        }
        assertEq(claimed, handler.claims());
        // Neighbours nobody claimed.
        _assertUnclaimed(8);
        _assertUnclaimed(253);
        _assertUnclaimed(258);
        _assertUnclaimed(type(uint256).max - 1);
        assertEq(drop.totalSupply(), 0);
    }

    /// @dev Shows the handler is not vacuous: it reaches both outcomes of a claim and of a sweep.
    function test_HandlerReachesEveryOutcome() public {
        handler.claim(1, 0, 0, 1);
        handler.deposit(1, 5 ether, false);
        handler.deposit(0, 1 ether, true);
        handler.sweep(0, 0);
        handler.advance(0, true);
        handler.advance(0, true);
        assertEq(handler.time(), UNLOCK);
        handler.claim(1, 0, 0, 0);
        assertEq(handler.claims(), 0);
        handler.claim(1, 0, 0, 1);
        handler.claim(2, 0, 0, 1);
        handler.claim(2, 12, 5, 1);
        assertEq(handler.claims(), 2);
        assertEq(handler.refusedClaims(), 3);
        handler.advance(0, true);
        handler.sweep(0, 0);
        handler.claim(3, 1, 1, 1);
        assertEq(handler.claims(), 3);
        handler.advance(0, true);
        assertEq(handler.time(), EXPIRY);
        handler.claim(3, 2, 2, 1);
        for (uint256 i = 5; i != 0; --i) {
            handler.sweep(1, i - 1);
            if (i != 1) handler.sweep(0, i - 1);
        }
        assertEq(address(drop).balance, 3 ether, "the bouncing recipient returned half");
        handler.sweep(0, 0);
        assertEq(address(drop).balance, 0);
        assertEq(handler.sweeps(), 2);
        assertEq(handler.refusedSweeps(), 10);
        invariant_EveryCallEndsAsSpecified();
        invariant_BalanceIsDepositsLessSweeps();
        invariant_RecordsAreFirstClaimsAndPermanent();
    }
}
