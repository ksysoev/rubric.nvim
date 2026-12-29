States

```mermaid
stateDiagram-v2
  [*] --> Draft
  Draft --> Review: submit
  Review --> Draft: reject
  Review --> [*]: approve
```

After
