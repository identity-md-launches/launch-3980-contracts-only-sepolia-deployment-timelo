// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {DropTestBase, TimeLockMerkleDropH08} from "./helpers/DropTestBase.sol";

contract DeploymentFactoryProbe {
    function deploy(bytes32 salt) external returns (TimeLockMerkleDropH08) {
        return new TimeLockMerkleDropH08{salt: salt}();
    }
}

contract DeploymentTest is DropTestBase {
    function test_ConstructorWorksBeforeDuringAndAfterWindow() public {
        uint256[6] memory timestamps = [uint256(0), UNLOCK - 1, UNLOCK, EXPIRY - 1, EXPIRY, type(uint256).max];
        for (uint256 i; i < timestamps.length; ++i) {
            vm.warp(timestamps[i]);
            TimeLockMerkleDropH08 deployed = new TimeLockMerkleDropH08();
            assertEq(deployed.owner(), OWNER);
            assertEq(deployed.MERKLE_ROOT(), ROOT);
            assertEq(deployed.isWindowOpen(), timestamps[i] >= UNLOCK && timestamps[i] < EXPIRY);
        }
    }

    function test_ZeroArgumentNonpayableConstructor() public {
        bytes memory initCode = type(TimeLockMerkleDropH08).creationCode;
        address created;
        assembly ("memory-safe") {
            created := create(0, add(initCode, 32), mload(initCode))
        }
        assertTrue(created != address(0));
        assertEq(TimeLockMerkleDropH08(payable(created)).owner(), OWNER);

        vm.deal(address(this), 1);
        assembly ("memory-safe") {
            created := create(1, add(initCode, 32), mload(initCode))
        }
        assertEq(created, address(0));
    }

    function test_FactoryAndOriginNeverBecomeOwner() public {
        DeploymentFactoryProbe factory = new DeploymentFactoryProbe();
        vm.prank(alice, bob);
        TimeLockMerkleDropH08 deployed = factory.deploy(keccak256("factory deployment fixture"));
        assertEq(deployed.owner(), OWNER);
        vm.warp(EXPIRY);
        vm.prank(address(factory));
        vm.expectRevert(TimeLockMerkleDropH08.Unauthorized.selector);
        deployed.sweepAfterExpiry(payable(alice));
        vm.prank(bob);
        vm.expectRevert(TimeLockMerkleDropH08.Unauthorized.selector);
        deployed.sweepAfterExpiry(payable(bob));
        vm.prank(OWNER);
        deployed.sweepAfterExpiry(payable(OWNER));
    }

    /// @dev Rehearses the supplied floor's reachable-opcode rule without environment-driven setup.
    function test_DeploymentSizesAndNoForbiddenRuntimeOpcodes() public view {
        assertLe(type(TimeLockMerkleDropH08).creationCode.length, 49152);
        bytes memory code = address(drop).code;
        assertGt(code.length, 0);
        assertLe(code.length, 24576);
        bool reachable = true;
        for (uint256 i; i < code.length; ++i) {
            uint8 op = uint8(code[i]);
            if (op == 0x5b) reachable = true;
            if (op >= 0x60 && op <= 0x7f) {
                i += op - 0x5f;
                continue;
            }
            if (reachable) {
                assertTrue(op != 0xf4 && op != 0xf2 && op != 0xff, "forbidden runtime opcode");
            }
            if (op == 0x00 || op == 0x56 || op == 0xf3 || op == 0xfd || op == 0xfe || op == 0xff) {
                reachable = false;
            }
        }
    }

    function testFuzz_ConstructorNeverDependsOnTimestamp(uint256 timestamp) public {
        vm.warp(timestamp);
        TimeLockMerkleDropH08 deployed = new TimeLockMerkleDropH08();
        assertGt(address(deployed).code.length, 0);
        assertEq(deployed.owner(), OWNER);
        assertEq(deployed.DROP_HOUR(), 8);
        assertFalse(deployed.isClaimed(0));
    }
}
