# LockBox — Vote-Escrowed Token Power System

A vote-escrow (veToken) protocol on Stacks. Lock STX for a chosen duration and receive voting power proportional to both lock amount and lock duration. Longer locks earn more influence.

## Power Calculation
```
vote_power = amount × (1 + 3 × lock_duration / MAX_LOCK_DURATION)
```

| Lock Duration | Multiplier | Example (1000 STX) |
|--------------|-----------|-------------------|
| 7 days (min) | ~1.0× | ~1000 power |
| 6 months | ~1.85× | ~1850 power |
| 1 year | ~2.5× | ~2500 power |
| 2 years (max) | 4.0× | ~4000 power |

## Features

- Linear power scaling with both amount and duration
- Increase lock amount without resetting duration
- Extend lock duration for more power
- STX rewards distributed via accumulator index
- Vote delegation without moving tokens
- Power snapshots for governance compatibility

## Usage

### Create a Lock
```clarity
(contract-call? .escrow create-lock u10000000000 u52560 "governance")
```

### Collect Rewards
```clarity
(contract-call? .escrow collect-rewards)
```

### Extend Lock
```clarity
(contract-call? .escrow extend-lock u52560)
```

### Withdraw After Unlock
```clarity
(contract-call? .escrow withdraw)
```

## Error Codes

| Code | Constant | Meaning |
|------|----------|---------|
| u600 | ERR_UNAUTHORIZED | Admin-only operation |
| u601 | ERR_LOCK_NOT_FOUND | No lock for this address |
| u602 | ERR_LOCK_EXISTS | Address already has a lock |
| u603 | ERR_LOCK_EXPIRED | Lock has passed unlock block |
| u604 | ERR_LOCK_ACTIVE | Cannot withdraw before unlock |
| u605 | ERR_DURATION_TOO_SHORT | Below 7-day minimum |
| u606 | ERR_DURATION_TOO_LONG | Exceeds 2-year maximum |
| u607 | ERR_ZERO_AMOUNT | Amount must be positive |
| u608 | ERR_BELOW_MINIMUM | Below 1 STX minimum |
| u609 | ERR_ALREADY_WITHDRAWN | Position already unlocked |
| u610 | ERR_EXTENSION_TOO_SHORT | Extension must be ≥ 7 days |
| u611 | ERR_REWARDS_EMPTY | No rewards to claim |
