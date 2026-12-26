# How an order works

## Checkout

```mermaid
flowchart LR
  A[Cart] --> B{Paid?}
  B -->|yes| C[Ship]
```

## Payment

```mermaid
sequenceDiagram
  participant S as Shop
  participant B as Bank
  S->>B: Charge the card
  B-->>S: Approved
```

The order ships the same day.
