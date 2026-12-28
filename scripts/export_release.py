#!/usr/bin/env python3
"""Export the verified Foundry build for the launch service; never signs or broadcasts."""

import hashlib
import json
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
NAME = "TimeLockMerkleDropH08"
artifact = json.loads((ROOT / f"out/{NAME}.sol/{NAME}.json").read_text())
metadata = artifact["metadata"]
version = metadata["compiler"]["version"]
if version != "0.8.24+commit.e11b9ed9":
    raise SystemExit(f"Expected pinned Solidity 0.8.24, received {version}")
if metadata["settings"]["metadata"]["bytecodeHash"] != "none":
    raise SystemExit("The release must omit the metadata hash")
for key in ("bytecode", "deployedBytecode"):
    if artifact[key].get("linkReferences"):
        raise SystemExit(f"Unexpected external library link in {key}")
    if not bytes.fromhex(artifact[key]["object"].removeprefix("0x")):
        raise SystemExit(f"Empty {key}")
if artifact["deployedBytecode"].get("immutableReferences"):
    raise SystemExit("Unexpected runtime patching requirement")
constructor = next(entry for entry in artifact["abi"] if entry["type"] == "constructor")
if constructor["inputs"] or constructor["stateMutability"] != "nonpayable":
    raise SystemExit("Expected zero-argument, nonpayable constructor")

source_hashes = {}
for relative in sorted(metadata["sources"]):
    content = (ROOT / relative).read_bytes()
    keccak = subprocess.run(
        ["cast", "keccak", "0x" + content.hex()],
        check=True,
        capture_output=True,
        text=True,
    ).stdout.strip()
    if keccak != metadata["sources"][relative]["keccak256"]:
        raise SystemExit(f"Build is stale; rebuild after changes to {relative}")
    source_hashes[relative] = hashlib.sha256(content).hexdigest()

release = {
    "contract": NAME,
    "source": f"src/{NAME}.sol",
    "compilerVersion": version,
    "compilerSettings": metadata["settings"],
    "targetChain": {"name": "Sepolia", "chainId": 11155111},
    "constructorArguments": [],
    "deploymentValueWei": "0",
    "owner": "0x293a101C65A367263141E0F354f1c6fCD190CEf3",
    "constants": {
        "DROP_HOUR": 8,
        "UNLOCK_AT": 1798678800,
        "EXPIRES_AT": 1798765200,
        "MERKLE_ROOT": "0xe1796a0d78a1800f14c2650328d2be5360a8870568778713b231db3f0b2aab44",
        "symbol": "TLMD08",
        "totalSupply": 0,
    },
    "deploymentStatus": "not_deployed_by_this_assignment",
    "deployedAddress": None,
    "deploymentTransactionHash": None,
    "claimDataset": None,
    "sourceSha256": source_hashes,
    "abi": artifact["abi"],
    "creationBytecode": artifact["bytecode"]["object"],
    "runtimeBytecode": artifact["deployedBytecode"]["object"],
    "methodIdentifiers": artifact["methodIdentifiers"],
    "notes": [
        "Build handoff only, not a launch manifest or evidence of deployment.",
        "The launch service supplies the confirmed address and transaction after deployment.",
        "The participant dataset, leaf schema and nonempty membership proofs were not supplied.",
        "The specified API permits an empty proof with leaf equal to the public Merkle root.",
        "Claims bind neither index nor caller to the leaf and do not enforce an eight-seat cap.",
        "No deployment, proof dataset, address or transaction has been fabricated.",
    ],
}
output = ROOT / f"deployment/{NAME}.json"
output.parent.mkdir(exist_ok=True)
output.write_text(json.dumps(release, indent=2) + "\n")
decoded = json.loads(output.read_text())
assert decoded == release
print(f"Exported {output.relative_to(ROOT)}")
print(f"Creation: {len(bytes.fromhex(release['creationBytecode'][2:]))} bytes")
print(f"Runtime: {len(bytes.fromhex(release['runtimeBytecode'][2:]))} bytes")
