Left to right

```mermaid
graph LR
  %% A retry loop.
  A[Fetch] --> B[Parse<br>input]
  B --> C[Done]
  B --> D[Retry]
  D --> A
```

After
