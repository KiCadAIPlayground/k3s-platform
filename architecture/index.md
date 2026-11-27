---
title: "Architecture model"
description: "LikeC4 model of the k3s platform. Source of truth: architecture/ in KiCadAIPlayground/k3s-platform."
tags:
  - architecture
---

# Architecture model

Rendered from the LikeC4 model in `architecture/` of the `k3s-platform` repo. Edit the `.c4` files there (pull request), not this page.

## Landscape

```likec4-view
landscape
```

## Inside the cluster

```likec4-view
cluster
```

## Identity flow

```likec4-view dynamic-variant=sequence
identityFlow
```

## MCP flow

```likec4-view dynamic-variant=sequence
mcpFlow
```

## Burst pool

```likec4-view
burstPool
```
