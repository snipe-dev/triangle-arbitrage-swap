// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/*
    DSR_WRAPPED_FLASH

    Flash triangle arbitrage contract based on Uniswap V3 flash swap mechanics.

    Flow overview:
    - Flash loan is taken from Uniswap V3 pool
    - Two swaps are executed inside the callback
    - Loan is repaid in the same token
    - Net profit is converted to ETH
    - ETH is distributed between receiver and builder (MEV bribe)
*/

interface IUniswapV2Pair {
    function swap(
        uint amount0Out,
        uint amount1Out,
        address to,
        bytes calldata data
    ) external;

    function getReserves()
    external
    view
    returns (uint112 reserve0, uint112 reserve1, uint32 blockTimestampLast);
}

interface IUniswapV3Pair {
    function swap(
        address recipient,
        bool zeroForOne,
        int256 amountSpecified,
        uint160 sqrtPriceLimitX96,
        bytes calldata data
    ) external returns (int256 amount0, int256 amount1);
}

interface IERC20 {
    function transfer(address to, uint256 value) external returns (bool);
    function balanceOf(address account) external view returns (uint256);
}

interface IWETH is IERC20 {
    function deposit() external payable;
    function withdraw(uint256 amount) external;
}

contract DSR_WRAPPED_FLASH {

    /// @notice Address receiving final arbitrage profit
    address internal receiver;

    /// @notice Wrapped native token
    address internal immutable WETH =
    0xbb4CdB9CBd36B01bD1cBaEBF2De08d9173bc095c;

    /// @notice Callback routing flag (flash vs regular V3 swap)
    bool internal inWrap = false;

    constructor() {
        receiver = msg.sender;
    }

    /*
        Describes full triangle arbitrage route
    */
    struct SwapPath {
        address tokenIn;      // Flash borrowed token
        address tokenMid;     // Intermediate token
        address tokenOut;     // Repayment token
        address wrapper;      // Uniswap V3 flash pool
        address pair1;        // First swap pair
        address pair2;        // Second swap pair
        uint8 ver1;           // pair1 version (2 or 3)
        uint8 ver2;           // pair2 version (2 or 3)
        uint128 amountIn;     // Flash loan amount
    }

    /*
        Builder / validator incentive configuration
    */
    struct Builder {
        address builder;      // Builder address
        uint24 bribePercent;  // Bribe in basis points
        uint64 minProfit;     // Minimum required profit
    }

    /*
        Executes flash triangle arbitrage.

        - Initiates Uniswap V3 flash swap
        - Performs two swaps inside callback
        - Repays loan
        - Distributes profit and optional builder bribe
    */
    function arbTriangle(
        SwapPath calldata path,
        Builder calldata bribe
    ) external returns (uint256) {

        bool zeroForOne = path.tokenIn > path.tokenOut;

        int256 amountSpecified =
                -int256(uint256(path.amountIn));

        uint160 sqrtPriceLimitX96 = zeroForOne
            ? uint160(4295128739) + 1
            : uint160(
                1461446703485210103287273052203988822378723970342
            ) - 1;

        bytes memory data = abi.encode(path);

        uint256 balanceBefore =
                                IERC20(path.tokenOut).balanceOf(address(this));

        inWrap = true;

        IUniswapV3Pair(path.wrapper).swap(
            address(this),
            zeroForOne,
            amountSpecified,
            sqrtPriceLimitX96,
            data
        );

        uint256 balanceAfter =
                                IERC20(path.tokenOut).balanceOf(address(this));

        uint256 profitAmount =
            balanceAfter - balanceBefore;

        _takeProfitAndBribe(
            profitAmount,
            path.tokenOut,
            path.wrapper,
            bribe.builder,
            bribe.bribePercent,
            bribe.minProfit
        );

        return profitAmount;
    }

    /*
        Converts profit to ETH and distributes funds.

        - Enforces minimum profit
        - Converts token profit to WETH if required
        - Unwraps WETH into ETH
        - Pays receiver and optional builder bribe
    */
    function _takeProfitAndBribe(
        uint256 profitAmount,
        address token,
        address pair,
        address builder,
        uint24 bribePercent,
        uint64 minProfit
    ) internal {
        require(profitAmount > minProfit, "DSR: NO_PROFIT");

        uint256 profit = profitAmount;

        if (token != WETH) {
            _swap(pair, token, WETH, profitAmount, 3);
            profit = IWETH(WETH).balanceOf(address(this));
        }

        IWETH(WETH).withdraw(profit);

        uint256 bribe = 0;

        if (builder != address(0) && bribePercent != 0) {
            bribe = (profit * bribePercent) / 10000;
            profit = profit - bribe;
        }

        if (profit > 0) {
            TransferHelper.safeTransferETH(receiver, profit);
        }

        if (bribe > 0) {
            TransferHelper.safeTransferETH(builder, bribe);
        }
    }

    /*
        Flash swap callback handler.

        Executes triangle swaps and repays flash loan.
    */
    function _wrapCallback(
        bytes calldata data
    ) internal {
        (
            int256 amount0Delta,
            int256 amount1Delta,
            bytes memory txdata
        ) = abi.decode(data, (int256, int256, bytes));

        SwapPath memory path =
                            abi.decode(txdata, (SwapPath));

        require(
            msg.sender == path.wrapper,
            "DSR: NOT_LOAN_PAIR"
        );

        uint256 amountOutMid = _swap(
            path.pair1,
            path.tokenIn,
            path.tokenMid,
            path.amountIn,
            path.ver1
        );

        uint256 amountOut = _swap(
            path.pair2,
            path.tokenMid,
            path.tokenOut,
            amountOutMid,
            path.ver2
        );

        uint256 repayAmount =
            amount0Delta > 0
                ? uint256(amount0Delta)
                : uint256(amount1Delta);

        require(
            amountOut >= repayAmount,
            "DSR: REPAY_FAILED"
        );

        TransferHelper.safeTransfer(
            path.tokenOut,
            path.wrapper,
            repayAmount
        );
    }

    /*
        Executes token swap via Uniswap V2 or V3.
    */
    function _swap(
        address pair,
        address tokenIn,
        address tokenOut,
        uint256 amountIn,
        uint8 v
    ) internal returns (uint256 amountOut) {

        require(v == 2 || v == 3, "DSR: PAIR_VERSION");

        bool zeroForOne = tokenIn < tokenOut;

        uint256 balanceBefore =
                                IERC20(tokenOut).balanceOf(address(this));

        if (v == 2) {
            _swapV2(pair, tokenIn, amountIn, zeroForOne);
        } else {
            _swapV3(pair, tokenIn, amountIn, zeroForOne);
        }

        uint256 balanceAfter =
                                IERC20(tokenOut).balanceOf(address(this));

        amountOut = balanceAfter - balanceBefore;

        require(amountOut > 0, "DSR: NO_TOKENS_RECEIVED");
    }

    /*
        Executes Uniswap V2 style swap.
    */
    function _swapV2(
        address pair,
        address tokenIn,
        uint256 amountIn,
        bool zeroForOne
    ) internal {

        (uint112 reserve0, uint112 reserve1, ) =
                                IUniswapV2Pair(pair).getReserves();

        (uint reserveIn, uint reserveOut) =
            zeroForOne
                ? (reserve0, reserve1)
                : (reserve1, reserve0);

        uint amountOutCalc =
                        _getAmountOut(amountIn, reserveIn, reserveOut);

        require(
            amountOutCalc > 0,
            "DSR: INSUFFICIENT_OUTPUT_AMOUNT"
        );

        TransferHelper.safeTransfer(
            tokenIn,
            pair,
            amountIn
        );

        uint amount0Out =
            zeroForOne ? 0 : amountOutCalc;

        uint amount1Out =
            zeroForOne ? amountOutCalc : 0;

        IUniswapV2Pair(pair).swap(
            amount0Out,
            amount1Out,
            address(this),
            new bytes(0)
        );
    }

    /*
        Executes Uniswap V3 exact input swap.
    */
    function _swapV3(
        address pair,
        address tokenIn,
        uint256 amountIn,
        bool zeroForOne
    ) internal {

        int256 amountSpecified =
                            int256(amountIn);

        uint160 sqrtPriceLimitX96 = zeroForOne
            ? uint160(4295128739) + 1
            : uint160(
                1461446703485210103287273052203988822378723970342
            ) - 1;

        bytes memory data =
                            abi.encode(pair, tokenIn);

        IUniswapV3Pair(pair).swap(
            address(this),
            zeroForOne,
            amountSpecified,
            sqrtPriceLimitX96,
            data
        );
    }

    /*
        Callback for regular Uniswap V3 swaps.
        Pays required token amount to the pool.
    */
    function _swapCallback(
        bytes calldata data
    ) internal {

        (
            int256 amount0Delta,
            int256 amount1Delta,
            bytes memory txdata
        ) = abi.decode(data, (int256, int256, bytes));

        (address pair, address tokenIn) =
                            abi.decode(txdata, (address, address));

        require(msg.sender == pair, "DSR: NOT_AUTHORIZED");

        uint256 amountToPay =
                            uint256(
                amount0Delta > 0
                    ? amount0Delta
                    : amount1Delta
            );

        if (amountToPay > 0) {
            TransferHelper.safeTransfer(
                tokenIn,
                pair,
                amountToPay
            );
        }
    }

    /*
        Uniswap V2 constant product formula with 0.3% fee.
    */
    function _getAmountOut(
        uint amountIn,
        uint reserveIn,
        uint reserveOut
    ) internal pure returns (uint amountOut) {

        require(amountIn > 0, "DSR: INSUFFICIENT_INPUT");
        require(
            reserveIn > 0 && reserveOut > 0,
            "DSR: INSUFFICIENT_LIQUIDITY"
        );

        uint amountInWithFee = amountIn * 997;
        uint numerator = amountInWithFee * reserveOut;
        uint denominator =
            reserveIn * 1000 + amountInWithFee;

        amountOut = numerator / denominator;
    }

    /*
        Emergency fund recovery function.
    */
    function rescue(address token) external {
        require(msg.sender == receiver, "DSR: NOT_OWNER");

        if (token == address(0)) {
            uint256 bal = address(this).balance;
            require(bal > 0, "DSR: NO_ETH");
            TransferHelper.safeTransferETH(receiver, bal);
        } else {
            uint256 bal =
                                    IERC20(token).balanceOf(address(this));
            require(bal > 0, "DSR: NO_TOKEN");
            TransferHelper.safeTransfer(token, receiver, bal);
        }
    }

    /*
        Fallback router for Uniswap V3 callbacks.
    */
    fallback() external {
        if (inWrap) {
            inWrap = false;
            _wrapCallback(msg.data[4:]);
        } else {
            _swapCallback(msg.data[4:]);
        }
    }

    receive() external payable {}
}

library TransferHelper {

    function safeTransfer(
        address token,
        address to,
        uint256 value
    ) internal {
        (bool success, bytes memory data) =
                            token.call(
                abi.encodeWithSelector(
                    IERC20.transfer.selector,
                    to,
                    value
                )
            );
        require(
            success &&
            (data.length == 0 ||
                abi.decode(data, (bool))),
            "ST"
        );
    }

    function safeTransferETH(
        address to,
        uint256 value
    ) internal {
        (bool success, ) =
                            to.call{value: value}(new bytes(0));
        require(success, "STE");
    }
}
