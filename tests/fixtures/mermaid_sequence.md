Signing in

```mermaid
sequenceDiagram
  autonumber
  actor U as User
  participant W as Web app
  participant A as Auth
  participant D as Database
  U->>+W: Sign in
  W->>+A: Check password
  A->>D: Find user
  D-->>A: User
  A->>A: Verify hash
  alt Password matches
    A-->>W: Token
    W-->>U: Welcome
  else Wrong password
    A-->>W: Denied
    W--xU: Try again
  end
  deactivate A
  deactivate W
  Note over U,W: Session lasts an hour
  loop Every minute
    W-)A: Refresh
  end
```

After
