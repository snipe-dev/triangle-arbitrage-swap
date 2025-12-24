export const DSR_ABI = [
    {
        inputs: [
            {
                components: [
                    { internalType: "address", name: "tokenIn", type: "address" },
                    { internalType: "address", name: "tokenMid", type: "address" },
                    { internalType: "address", name: "tokenOut", type: "address" },
                    { internalType: "address", name: "wrapper", type: "address" },
                    { internalType: "address", name: "pair1", type: "address" },
                    { internalType: "address", name: "pair2", type: "address" },
                    { internalType: "uint8", name: "ver1", type: "uint8" },
                    { internalType: "uint8", name: "ver2", type: "uint8" },
                    { internalType: "uint128", name: "amountIn", type: "uint128" }
                ],
                internalType: "struct DSR_WRAPPED_FLASH.SwapPath",
                name: "path",
                type: "tuple"
            },
            {
                components: [
                    { internalType: "address", name: "builder", type: "address" },
                    { internalType: "uint24", name: "bribePercent", type: "uint24" },
                    { internalType: "uint64", name: "minProfit", type: "uint64" }
                ],
                internalType: "struct DSR_WRAPPED_FLASH.Builder",
                name: "bribe",
                type: "tuple"
            }
        ],
        name: "arbTriangle",
        outputs: [
            { internalType: "uint256", name: "", type: "uint256" }
        ],
        stateMutability: "nonpayable",
        type: "function"
    }
] as const;
