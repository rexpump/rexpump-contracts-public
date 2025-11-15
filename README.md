# RexPump Protocol - README
## Overview
The RexPump protocol is an innovative platform designed to revolutionize the way memecoins are launched and traded. With a focus on creating sustainable "meme economies," the RexPump protocol introduces features that ensure a fair, transparent, and risk-free launch environment for all participants, from developers to traders. By integrating mechanisms like Progressive Bid Walls and decentralized revenue-sharing models, RexPump aligns the incentives of all stakeholders towards long-term success rather than short-term gains.

## Key Features
1. **Buyback and Bid Wall**:
   - Trading fees are allocated towards buybacks through Progressive Bid Walls, which start just below the current spot price and adjust upward as the price increases. This mechanism helps stabilize the coin's value and ensures continuous market activity.

2. **Meme Economies**:
   - Coin holders have the power to halt Progressive Bid Walls and instead accumulate revenue in a treasury. This treasury can be utilized in ways determined by the token holders, fostering a community-driven economy.

3. **Devs Get Revs**:
   - Developers receive a percentage of all trading fees. This aligns their incentives with the long-term health of the memecoin, encouraging them to focus on sustainable growth rather than quick pumps and dumps. Dev Revs are always converted to our native token using our Internal Swap Pool. This means no negative token dumps to get fees.

4. **Risk-Free Fair Launch**:
   - During the initial fair launch period, all proceeds are funneled back into a Progressive Bid Wall. This allows early buyers to exit at their entry price (minus the AMM fee), ensuring that no party has an unfair advantage, and guaranteeing a fair launch for all participants.

## Why RexPump?
Memecoin launchpads have traditionally been extractive, often benefitting Key Opinion Leaders (KOLs), MEV operators, and even validators at the expense of the broader community. The RexPump protocol seeks to disrupt this model by creating an environment where launching a coin is not only fun and fair but also gives users a better chance of profit. By enabling the formation of true "meme economies" and rewarding developers through revenue sharing, RexPump offers a fresh, degen-centric approach to memecoin launches.

## Getting Started
To start using the RexPump protocol, please refer to our documentation which provides detailed instructions on setting up, launching, and managing your memecoin within the RexPump ecosystem.

For further assistance, feel free to reach out to our team through our official communication channels.

## Contracts
### RexPump Addresses - Zilliqa Network
| Contract              | Zilliqa Mainnet | Zilliqa Testnet |
|-----------------------|-----------------|-----------------|
| FeeExemptions         | TBD             | TBD             |
| MarketCappedPrice     | TBD             | TBD             |
| PositionManager       | TBD             | TBD             |
| BidWall               | TBD             | TBD             |
| FairLaunch            | TBD             | TBD             |
| TreasuryActionManager | TBD             | TBD             |
| Notifier              | TBD             | TBD             |
| Memecoin              | TBD             | TBD             |
| MemecoinTreasury      | TBD             | TBD             |
| RexPump               | TBD             | TBD             |
| StaticFeeCalculator   | TBD             | TBD             |
| BuyBackAction         | TBD             | TBD             |
| BurnTokensAction      | TBD             | TBD             |
| RexPumpPremineZap     | TBD             | TBD             |
| ReferralEscrow        | TBD             | TBD             |
| PoolSwap              | TBD             | TBD             |

## Project Setup
We use [Foundry](https://book.getfoundry.sh/) for tests and deployment. Refer to installation instructions for foundry [here](https://github.com/foundry-rs/foundry#installation).

```sh
git clone https://github.com/yourusername/rexpump-contracts.git
cd rexpump-contracts
forge install
```

Copy `.env.sample` into `.env` and fill out the env variables.

### Tests

```sh
forge test
```

---

This README serves as a high-level introduction to the RexPump protocol. For more technical details, refer to the linked documentation and resources.
