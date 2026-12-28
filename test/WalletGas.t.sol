// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {DropTestBase, TimeLockMerkleDropH08} from "./helpers/DropTestBase.sol";
import {WalletGas} from "./helpers/WalletGas.sol";

/// @dev Refuses ETH unless it gets enough gas for real work, as a smart-contract wallet may.
contract GasHungryReceiver {
    uint256[8] public slots;

    receive() external payable {
        for (uint256 i; i < 8; ++i) {
            slots[i] = msg.value + i;
        }
    }
}

/// @notice sweepAfterExpiry forwards gas to the recipient and looks at whether that call failed, so it
///         must never "succeed" at the limit eth_estimateGas returns with the transfer skipped.
contract WalletGasLimitsTest is DropTestBase, WalletGas {
    function test_SweepDoesTheSameAtAWalletsGas() public {
        GasHungryReceiver hungry = new GasHungryReceiver();
        _fund(3 ether);
        vm.warp(EXPIRY);
        assertSameAtWalletGas(OWNER, address(drop), abi.encodeCall(drop.sweepAfterExpiry, (payable(bob))));
        assertSameAtWalletGas(
            OWNER, address(drop), abi.encodeCall(drop.sweepAfterExpiry, (payable(address(hungry))))
        );
        assertEq(address(drop).balance, 3 ether, "the search leaves nothing changed");
    }

    function test_EmptySweepDoesTheSameAtAWalletsGas() public {
        vm.warp(EXPIRY);
        assertSameAtWalletGas(OWNER, address(drop), abi.encodeCall(drop.sweepAfterExpiry, (payable(bob))));
    }

    function test_ClaimDoesTheSameAtAWalletsGas() public {
        vm.warp(UNLOCK);
        assertSameAtWalletGas(
            alice, address(drop), abi.encodeCall(drop.claim, (3, _leafFor(3), _proofFor(3)))
        );
        _assertUnclaimed(3);
    }

    /// @dev Whatever limit the owner sends, a sweep either moves everything or changes nothing.
    function testFuzz_SweepIsAllOrNothingAtAnyGas(uint256 gasLimit) public {
        GasHungryReceiver hungry = new GasHungryReceiver();
        _fund(1 ether);
        vm.warp(EXPIRY);
        gasLimit = bound(gasLimit, 1_000, 400_000);
        vm.prank(OWNER);
        (bool success,) = address(drop).call{gas: gasLimit}(
            abi.encodeCall(drop.sweepAfterExpiry, (payable(address(hungry))))
        );
        assertEq(address(hungry).balance, success ? 1 ether : 0);
        assertEq(address(drop).balance, success ? 0 : 1 ether);
        assertEq(hungry.slots(7), success ? 1 ether + 7 : 0);
    }
}
