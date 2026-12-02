# Big commit

A plain summary subject, then a body with a short paragraph and a typed list. Use exactly two `-m`: subject, then body.

## Subject

- Summarize the whole commit in plain English.
- **No type and no scope.** Never start it with `feat:`, `fix(web):`, or similar.
- Start with a capital letter. Keep it within 72 characters.

## Body

1. One paragraph of 1 to 3 sentences: why the change was needed and what it does overall. State any breaking change or migration here.
2. One blank line.
3. The list: one item per entry.

## List

- **Single app:** `- type: message`
- **Monorepo:** `- type(scope): message`

Rules:

- Every item has its own type. In a monorepo, every item also has exactly one scope.
- Start each message in lowercase. Proper names keep their case. Keep each item on one line.
- Only one entry? List its major parts, one item each, and choose a type for each part.
- Over 10 items? Merge items with the same type and scope, smallest first.
- Order by type: `feat`, `fix`, `refactor`, `perf`, `test`, `docs`, `style`, `build`, `ci`, `chore`, `revert`. Within a type, order by scope A to Z, then by importance.

## Template

Single app:

```bash
git commit -m "Plain summary of the whole commit" -m "Why the change was needed and what it does overall.

- type: first change
- type: second change"
```

Monorepo:

```bash
git commit -m "Plain summary of the whole commit" -m "Why the change was needed and what it does overall.

- type(scope): first change
- type(scope): second change"
```

## Example

```bash
git commit -m "Add passkey sign-in" -m "Users could only sign in with a password. This adds passkeys across the server and the web app, and stops expired sessions from being accepted.

- feat(server): add passkey registration and login endpoints
- feat(web): add a passkey button to the sign-in page
- fix(server): reject expired sessions"
```
