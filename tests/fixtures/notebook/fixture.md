---
title: Notebook fixture
author: latex-utils
jupytext:
  formats: md:myst
kernelspec:
  display_name: Python 3
  language: python
  name: python3
---

# Notebook fixture

This notebook exercises the whole executed-notebook pipeline. It deliberately
declares no LaTeX counter of its own: the table below has no caption, and pandoc
emits a `none` caption type for it, which needs the counter that latex-utils'
nbconvert template defines.

| Quantity | Value |
| -------- | ----- |
| alpha    | 1     |
| beta     | 2     |

```{code-cell} ipython3
---
tags: [hide-input]
---
# HIDDEN_INPUT_SENTINEL: this source must not appear in the PDF
hidden_total = sum(range(10))
print(f"HIDDEN_OUTPUT_SENTINEL total = {hidden_total}")
```

```{code-cell} ipython3
# SHOWN_INPUT_SENTINEL: this source must appear in the PDF
import numpy as np
import matplotlib.pyplot as plt

x = np.linspace(0, 2 * np.pi, 50)
fig, ax = plt.subplots(figsize=(4, 2.5))
ax.plot(x, np.sin(x))
ax.set_title("sine")
plt.show()
```
