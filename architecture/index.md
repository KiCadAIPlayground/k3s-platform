---
title: "Architecture model"
description: "LikeC4 model of the k3s platform. Source of truth: architecture/ in KiCadAIPlayground/k3s-platform."
tags:
  - architecture
---

# Architecture model

Rendered from the LikeC4 model in `architecture/` of the `k3s-platform` repo. Edit the `.c4` files there (pull request), not this page. Interactive version: <https://architecture.gedicke.dev> .

## Landscape

```likec4-view
landscape
```

## Inside the cluster

```likec4-view
cluster
```

## MCP gateway and targets

```likec4-view
mcpNamespace
```

## Browser flow

```likec4-view dynamic-variant=sequence
browserFlow
```

## Identity flow (MCP)

```likec4-view dynamic-variant=sequence
identityFlow
```

## Docs pipeline

```likec4-view dynamic-variant=sequence
docsPipeline
```

## Claude runner flow

```likec4-view dynamic-variant=sequence
runnerFlow
```

## Burst pool

```likec4-view
burstPool
```
