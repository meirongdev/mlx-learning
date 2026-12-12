# Unlimited-SVG 8-bit on the M2 Pro — image → SVG through mlx-vlm (2026-12-12)

**Verdict:** it fits and it is fast. A diagram converts in ~10 s; a detailed photo (13k tokens of SVG) takes ~100 s.
Peak memory is **5.3 GB** either way. The diagram came back almost exactly, with every label as a real `<text>`
element. The photo came back as a good scene trace, but **small Chinese text turned into made-up glyphs**.
Run it as a CLI, **not through omlx**, and not while mlx-serve holds an image model.

## Setup

| | |
|---|---|
| Machine | M2 Pro, 32 GB, 200 GB/s, GPU wired limit 27,648 MB (`make detect-machine`), AC power |
| Model | [`dennny123/Unlimited-SVG-mlx-8bit`](https://huggingface.co/dennny123/Unlimited-SVG-mlx-8bit) rev `943c534e`: 8-bit affine (group 64) MLX conversion of [`baidu/Unlimited-SVG`](https://huggingface.co/baidu/Unlimited-SVG) (DeepSeek-OCR architecture, 3.3B total / ~0.5B active MoE), 3.9 GB, in `models-svg/` |
| Runtime | the repo's own `infer_mlx.py` + `sam_chunked_attention.py`, in an isolated `uv run --no-project --python 3.12 --with mlx-vlm==0.8.1 --with pillow` environment: mlx-vlm 0.8.1, mlx 0.32.5, transformers 5.27.1. The project venv (mlx-vlm 0.6.3) is too old and was not touched |
| Pipeline | pad the image onto a gray 2048×2048 canvas (no tiling), prompt `<image> SVG:`, up to 30,000 new tokens |

**Why this build:** Xylolabs' comparison of the same 8-bit affine quantization found it close to bf16: KL 0.005, top-1
agreement 96.3%, 8/8 SVGs valid. Their 4-bit dropped to 92.8% top-1. dennny123's repo adds chunked SAM attention:
at 2048 px, the stock mlx-vlm SAM encoder materializes a heads × 16384 × 16384 bias per global-attention layer
(>6 GB per layer). Chunking it is numerically identical. Both scripts were read before running. They only do local
file I/O and the mlx-vlm calls.

**Why not omlx:** omlx 0.8.5 bundles mlx-vlm 0.8.1, which has the `deepseekocr` model, so omlx would load this
checkpoint. But it would run it at mlx-vlm's default view: `base_size=1024` plus tiles. The processor only knows the
512/640/1024/1280 sizes. This model was trained on one 2048 view, and the OpenAI chat API has no field for
`image_size` / `base_size` / `cropping`. That is why the weights live in `models-svg/`, not `models/`, which omlx
scans at startup.

## Results

| Input | Sampling | Prompt / generated tokens | Decode | Generation | Wall (incl. load) | MLX peak | Max RSS |
|---|---|---:|---:|---:|---:|---:|---:|
| Flowchart 1200×800 (synthetic: 5 boxes, a diamond, arrows, 9 labels): warm-up | greedy | 1,060 / 1,064 | 197.5 tok/s | 10.8 s | 16.2 s | 5.33 GB | 4.33 GB |
| Same flowchart, timed | greedy | 1,060 / 1,064 | **197.0 tok/s** | 8.1 s | **10.0 s** | 5.33 GB | 4.31 GB |
| Photo 1024² (`Qwen-Image-2.1-Turbo` teahouse: bamboo, tiled roof, rock, calligraphy) | temperature 0.6 | 1,060 / 13,082 | **136.7 tok/s** (mean) | 99.4 s | **101.4 s** | 5.33 GB | 4.32 GB |

- **The two greedy flowchart runs returned byte-identical SVG.** The prompt is always 1,060 tokens, because the 2048
  view becomes a fixed 1,057 image tokens.
- **Decode slows as the SVG grows:** 197 tok/s over the first ~1k tokens, a 137 tok/s mean over 13k. A complex image
  costs tokens, not memory: peak memory was the same 5.33 GB for both inputs.
- n = 1 per input (2 for the flowchart). The photo run is a sample at temperature 0.6, the range Baidu suggests for
  photos (0.5–0.8). Another seed would give a different trace.

## Output quality (eyeballed, not scored)

- **Flowchart:** nearly exact. Box geometry, fill colours, arrowheads and the diamond all came back. Every label is
  a `<text>` element with Arial and a `data-ocr` attribute, and `<g>` groups have semantic ids (`authentication`,
  `cached-decision`, `connection-labels`). The output is editable, not a traced bitmap.
- **Photo:** a convincing flat-vector scene, 114 `<path>`s with gradients: the roof tiles, bamboo, wall and rock. The
  large calligraphy (清风茶舍) was traced as paths and reads correctly. **The small subtitle (每日营业 早九点至晚十点)
  became made-up glyphs that only look like Chinese.** Don't rely on it for small CJK text in photos.
- **The SVG canvas is the padded square,** 1024×1024 user units for the 2048 view. A non-square input sits inside it:
  the 3:2 flowchart occupies `y` 171–853. To drop the pad, crop the `viewBox` to the input's aspect ratio.

## Memory budget

The M2 Pro's 27 GB GPU limit is already split between omlx (8 GB cap) and mlx-serve (19 GB), so this ~5.3 GB process
runs outside both budgets, like video. It fits beside omlx, but **not beside Qwen-Image-2.1-Turbo resident in
mlx-serve** (15.8 GB). Run it while mlx-serve holds no image model.

## Reproduce

```bash
make detect-machine
M=models-svg/dennny123__Unlimited-SVG-mlx-8bit
uv run --no-project --python 3.12 --with mlx-vlm==0.8.1 --with pillow \
  python $M/infer_mlx.py input.png --model $M --out output.svg --temperature 0   # 0.5–0.8 for photos
```

The script streams the SVG to stderr and prints `prompt tokens / generated / tok/s / peak mem` at the end. It writes
`output.svg` (the `<svg>` element, XML-checked) and `output.txt` (the raw text). Run it under `/usr/bin/time -l` for
wall time and RSS.
