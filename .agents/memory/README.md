# Agent memory

Rules for how agents work on this project: workflow, tools and collaboration habits. Each file holds one rule.

Product behavior and design do not belong here. They are described, as how things work, in [docs/ARCHITECTURE.md](../../docs/ARCHITECTURE.md), [docs/feature/](../../docs/feature/README.md) and [docs/code/](../../docs/code/README.md).

- [Worker prompts: spec, not code](handover-prompts-spec-not-code.md): orchestrator and handover prompts are detailed specs with short examples, never full source.
- [Manage Trakit actively](trakit-manage-actively.md): move cards to doing or review as work goes, and create missing ones. Changing status needs `task.move`.
- [Docs describe, never decide](docs-describe-not-decide.md): docs say how things work and are built. They never record decisions, approvals or rejections.
