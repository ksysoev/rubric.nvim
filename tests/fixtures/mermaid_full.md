A release

```mermaid
flowchart TD
  A([Push]) --> B{Tests?}
  B -->|pass| D
  B -. fail .-> F[Fix]
  subgraph D [Deploy]
    C[(Build)] ==> E((Ship))
  end
```

After
