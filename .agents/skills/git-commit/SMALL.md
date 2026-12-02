# Small commit

One entry, one line, no body.

- **Single app:** `type: message`
- **Monorepo:** `type(scope): message`

Rules:

- Use exactly one `-m`.
- Start the message in lowercase. Proper names keep their case.
- Keep the whole line within 72 characters. If it is longer, shorten the wording; do not add a body.
- Say what changed, not which files changed.

## Template

Single app:

```bash
git commit -m "type: message"
```

Monorepo:

```bash
git commit -m "type(scope): message"
```

## Examples

```bash
git commit -m "fix: reject expired sessions"
```

```bash
git commit -m "feat(admin): add CSV export to the orders table"
```
