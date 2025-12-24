import { ethers, Interface } from "ethers";
import { DSR_ABI } from "./abi.js";

/*
    Simple test executor for DSR_WRAPPED_FLASH contract.

    This file performs:
    - manual transaction construction
    - ABI encoding
    - raw transaction signing
    - direct RPC broadcast

    No bundles.
    No builders.
    No abstractions.

    Pure low-level execution.
*/

const RPC_URL = "http://157.90.130.238:8545";
const PRIVATE_KEY = "";

const CONTRACT_ADDRESS = "0xBc037C7B5ac9Db561d11ED4C6E056e05E9e4495E";

// RPC provider
const provider = new ethers.JsonRpcProvider(RPC_URL);

// ABI interface for encoding function calldata
const iface = new Interface(DSR_ABI);

/*
    Struct mirrors Solidity SwapPath
*/
type SwapPath = {
    tokenIn: string;
    tokenMid: string;
    tokenOut: string;
    wrapper: string;
    pair1: string;
    pair2: string;
    ver1: number;
    ver2: number;
    amountIn: bigint;
};

/*
    Struct mirrors Solidity Builder
*/
type Builder = {
    builder: string;
    bribePercent: number;
    minProfit: number;
};

async function testIdkfa(): Promise<void> {

    // Wallet used only for signing
    const wallet = new ethers.Wallet(PRIVATE_KEY, provider);

    /*
        Arbitrage route definition

        tokenIn   -> borrowed via flash swap
        tokenMid  -> intermediate hop
        tokenOut  -> repayment token
    */
    const path: SwapPath = {
        tokenIn: "0x8ac76a51cc950d9822d68b83fe1ad97b32cd580d",
        tokenMid: "0x963556de0eb8138e97a85f0a86ee0acd159d210b",
        tokenOut: "0xbb4cdb9cbd36b01bd1cbaebf2de08d9173bc095c",
        wrapper: "0xf2688fb5b81049dfb7703ada5e770543770612c4",
        pair1: "0x6804d8b2be83f8e38b26552ad445906c696a671c",
        pair2: "0x94bad9cdc0aedb114456ffd973f1a7602bd18522",
        ver1: 2,
        ver2: 2,
        amountIn: 9000000000000000000n
    };

    /*
        Builder configuration

        bribePercent is in basis points:
        5000 = 50%
    */
    const bribe: Builder = {
        builder: "0x4848489f0b2BEdd788c696e2D79b6b69D7484848",
        bribePercent: 5000,
        minProfit: 1_000_000
    };

    // Encode calldata for idkfa()
    const data = iface.encodeFunctionData("arbTriangle", [path, bribe]);

    // Manual nonce control
    const nonce = await wallet.getNonce();

    /*
        Raw transaction object.
        Built explicitly to keep full execution control.
    */
    const tx = {
        to: CONTRACT_ADDRESS,
        data,
        value: 0n,
        nonce,
        gasLimit: 10_000_000n,
        gasPrice: 1_000_000_000n,
        chainId: 56
    };

    // Sign transaction locally
    const signedTx = await wallet.signTransaction(tx);

    // Broadcast raw transaction
    const txHash = await provider.send(
        "eth_sendRawTransaction",
        [signedTx]
    );

    console.log("tx hash:", txHash);
}

testIdkfa().catch(console.error);
