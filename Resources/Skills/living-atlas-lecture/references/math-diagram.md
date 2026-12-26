# Inline math diagrams

In a `speakerNote`, put one JSON object between a line containing ```` ```atlas-diagram ```` and a closing line of three backticks. Use a separate fence for each figure. Keep the reasoning in Markdown outside the fence. The examples below use plain JSON for copying into a fence or a file.

## Preflight before writing notes

```sh
atlas blackboard validate-diagram --json figure.json
atlas blackboard validate-diagram --markdown note.md
```

Pass exactly one UTF-8 file path or inline string. For MCP use `validate_blackboard_diagram` with one string argument, `json` or `markdown`. Pass the decoded note Markdown, without the surrounding problems or tour JSON. The check runs locally, needs no project and accepts optional `--project DIR` or `project_dir`.

Inspect `result.valid`, `count`, `error_count`, `warning_count` and `diagrams` in the CLI reply or MCP text reply. MCP also returns the report directly in `structuredContent`. Check the expected fence count. A document with no recognized fences has count 0 and no errors. A successful command can report invalid diagrams. Each diagram has a zero-based `index`, optional `title`, `valid`, `stepCount` (declared steps), `svgBytes`, `sketchCount`, `errors` and `warnings`. Item indices are local to the base or the indicated zero-based step. Counts for the preview and marks use the final cumulative state.

Fix errors and rerun. Inspect warnings for clipped or overlapping labels, invisible branches and discontinuities. The teacher sees a localized notice for a failed block. If the drawing would require unsupported features, omit the block and use an equation, a table or a short construction instruction. Never embed executable code or raw SVG.

## Fields and coordinates

| Field | Meaning |
| --- | --- |
| `title`, `caption` | Optional plain text above and below the plot. Also escaped into SVG title and description. |
| `xRange`, `yRange` | Optional independent bounds `[min,max]`. Use increasing endpoints within ±10⁷, separated by at least 10⁻⁹. The same limits apply to domains. |
| `axes` | Default false. Draw each axis only if its zero coordinate is in range. Adds x, y and origin labels where applicable. |
| `equalAspect` | Default true. Equal pixels per unit keep circles round. False scales the axes independently to fill the available rectangle. |
| `items` | Required array of base items. It may be empty if steps supply items. |
| `steps` | Optional ordered array. Each step requires a string `label` and a nonempty `items` array. |

Use mathematical `[x,y]` coordinates, positive right and up. The teleprompter and preflight use a **560 × 340** SVG viewBox (28:17), with a 28-unit margin on each side. Equal scaling centers the smaller fit in 504 × 284. The standalone Swift renderer defaults to 560 × 320 unless dimensions are passed. The editable board version defaults to 440 × 280.

All layers share one viewport. Each omitted range fits the geometry and sampled curves across all steps, includes zero when axes are enabled, and adds 6% on each side (1 unit for a near-zero span). Automatic y fitting trims isolated extremes for the estimate and caps curve bounds at ±10⁷. Specify both ranges for asymptotes or precise comparisons. Paths are clipped at the viewport. A label outside it is omitted. The checker estimates label widths for ASCII and CJK at the final SVG positions, so inspect the actual type size and spacing.

Steps accumulate. The first displayed state contains the base and step 0. Each following state adds its items and retains the previous geometry. For an initial state with no auxiliary lines, put the initial geometry in step 0 with an empty base. 「放入黑板」 converts the selected state to editable `CanvasSketchElement` marks, including axes and labels. When there is space, the app adds and selects the group on the temporary lecture layer in one undoable action. Curves become sampled paths and shaded polygons use translucent strokes behind their outlines. Save temporary ink before leaving if it should persist.

## Items

| `kind` | Geometry and meaningful properties |
| --- | --- |
| `line`, `arrow` | `points` with at least two vertices. Consecutive vertices form a path. The arrowhead is at the original final vertex when visible. |
| `circle` | `center` and positive `radius` ≤ 10⁷, or two `points` for center and rim. Optional `fill`, `fillOpacity`. |
| `polygon`, `region` | At least three vertices in `points`, closed automatically. Supply the actual boundary of an inequality region. Both use `fillOpacity`, default 0.18. Use 0 for outline only. |
| `dot` | Exactly one point in `points`. Optional `hollow` (default false) and offset plain-text `label`. |
| `label` | Exactly one point in `points`, with nonblank centered `text`. |
| `polynomial` | Two `points` give increasing x limits. Their y values are ignored. `coefficients` has 1–7 numbers in ascending powers from the constant. Optional `samples`. |
| `curve` | `expr`, `domain`, optional `samples` and `label` at the last visible sample. |
| `piecewise` | Nonempty `pieces` array of branches with `expr`, `domain`, optional `openLeft` and `openRight`. Optional `samples` applies per branch. |

Use `color` from `ink|blue|red|green|amber|purple|muted` (default ink). Paths and outlines accept `width` from 0.1 to 24 (default 1.8 for ink, 2.4 otherwise) and `dashed` (default false). Dots and text have fixed preview sizes. `fillOpacity` ranges from 0 to 1. A circle defaults to unfilled, `fill:true` defaults to 0.18, explicit opacity alone enables fill, and `fill:false` disables it. Keep `label` and item `text` within 512 UTF-8 bytes. Only the listed properties have drawing semantics for each kind.

Compute intersections and tangencies separately. Mark a verified intersection with a dot and draw a tangent through two points on the tangent line. Use dashed auxiliary lines for constructions. Project 3D vertices to 2D yourself and use solid visible edges and dashed hidden edges. No automatic solver, visibility calculation or 3D camera is provided.

## MathExpr and sampling

Use the single variable `x`, decimal or scientific literals, constants `pi`, `π`, `e`, parentheses, unary signs, `+`, `-`, `*`, `/`, `^`, implicit multiplication such as `2x` or `(x+1)exp(-x)`, and absolute-value bars `|...|`. Powers associate right and bind above unary minus. Use parentheses for every function call.

Supported functions are `exp`, `ln`, `log` (natural), `log10`, `sin`, `cos`, `tan` (radians), `abs`, `sqrt`, `floor`, `ceil` and `sign`. Limits are 480 UTF-8 bytes, 240 Unicode scalars and depth 32 for parsing and the expression tree. Keep logarithm arguments positive and square-root arguments nonnegative. Division by zero, undefined real powers and non-finite intermediates yield no point. The plot also skips magnitudes ≥ 10¹⁰⁰.

Sampling uses 256 intervals by default, clamped to 2 through the smaller of 1024 and floor(32768 / number of plotted branches). Explicit x bounds resample the visible slice. Undefined samples and detected jumps split polylines. The renderer also skips segments with vertical change over ten viewport heights. Sampling can miss narrow features or poles. Split known branches explicitly and draw a dashed asymptote if relevant. More than half unusable samples triggers a warning. No usable samples is an error. Each finite piece endpoint is marked closed unless its open flag is true. Shared closed points cover hollow points. Clipping creates no extra endpoint dots.

## Authoring schema

JSON Schema draft 2020-12. The schema describes the supported authoring fields. Omit unused fields. Swift decoding ignores unknown keys. Preflight additionally checks ordering, UTF-8 limits, sample values, visibility and rendering. Each block allows **128 KiB** (131072 bytes), **1–120 items total** across the base and steps, **≤121 layers** including the base and **≤120 pieces total**. A preview with no visible shapes or no valid board marks fails.

```json-schema
{
  "$schema": "https://json-schema.org/draft/2020-12/schema",
  "type": "object",
  "required": ["items"],
  "properties": {
    "title": {"type":"string"}, "caption": {"type":"string"},
    "xRange": {"$ref":"#/$defs/pair"}, "yRange": {"$ref":"#/$defs/pair"},
    "axes": {"type":"boolean","default":false}, "equalAspect": {"type":"boolean","default":true},
    "items": {"$ref":"#/$defs/items"},
    "steps": {"type":"array","maxItems":120,"items":{
      "type":"object","required":["label","items"],
      "properties":{"label":{"type":"string"},"items":{"$ref":"#/$defs/items","minItems":1}}
    }}
  },
  "$defs": {
    "pair": {"type":"array","minItems":2,"maxItems":2,"items":{"type":"number","minimum":-1e7,"maximum":1e7}},
    "expr": {"type":"string","minLength":1,"maxLength":240},
    "piece": {
      "type":"object","required":["expr","domain"],
      "properties":{"expr":{"$ref":"#/$defs/expr"},"domain":{"$ref":"#/$defs/pair"},
                    "openLeft":{"type":"boolean"},"openRight":{"type":"boolean"}}
    },
    "items": {"type":"array","maxItems":120,"items":{"$ref":"#/$defs/item"}},
    "item": {
      "type":"object","required":["kind"],
      "properties":{
        "kind":{"enum":["line","arrow","circle","polygon","region","dot","label","polynomial","curve","piecewise"]},
        "points":{"type":"array","items":{"$ref":"#/$defs/pair"}},
        "center":{"$ref":"#/$defs/pair"},"radius":{"type":"number","exclusiveMinimum":0,"maximum":1e7},
        "coefficients":{"type":"array","minItems":1,"maxItems":7,"items":{"type":"number"}},
        "domain":{"$ref":"#/$defs/pair"},"expr":{"$ref":"#/$defs/expr"},"samples":{"type":"integer"},
        "pieces":{"type":"array","minItems":1,"maxItems":120,"items":{"$ref":"#/$defs/piece"}},
        "color":{"enum":["ink","blue","red","green","amber","purple","muted"]},
        "width":{"type":"number","minimum":0.1,"maximum":24},"dashed":{"type":"boolean"},
        "fill":{"type":"boolean"},"fillOpacity":{"type":"number","minimum":0,"maximum":1},"hollow":{"type":"boolean"},
        "label":{"type":"string","maxLength":512},"text":{"type":"string","pattern":"\\S","maxLength":512}
      },
      "oneOf":[
        {"properties":{"kind":{"enum":["line","arrow"]},"points":{"minItems":2}},"required":["points"]},
        {"properties":{"kind":{"enum":["polygon","region"]},"points":{"minItems":3}},"required":["points"]},
        {"properties":{"kind":{"const":"circle"}},"oneOf":[
          {"required":["center","radius"]},
          {"required":["points"],"properties":{"points":{"minItems":2,"maxItems":2}},"not":{"anyOf":[{"required":["center"]},{"required":["radius"]}]}}
        ]},
        {"properties":{"kind":{"const":"dot"},"points":{"minItems":1,"maxItems":1},"label":{"pattern":"\\S"}},"required":["points"]},
        {"properties":{"kind":{"const":"label"},"points":{"minItems":1,"maxItems":1}},"required":["points","text"]},
        {"properties":{"kind":{"const":"polynomial"},"points":{"minItems":2,"maxItems":2}},"required":["points","coefficients"]},
        {"properties":{"kind":{"const":"curve"}},"required":["expr","domain"]},
        {"properties":{"kind":{"const":"piecewise"}},"required":["pieces"]}
      ]
    }
  }
}
```

## Seven syntax examples

### 1. Two curves and one intersection

```json
{"axes":true,"items":[
  {"kind":"curve","expr":"(x+2)*exp(-x)","domain":[-1,4],"color":"blue"},
  {"kind":"curve","expr":"|2-x|","domain":[-1,4],"color":"red"},
  {"kind":"dot","points":[[0,2]]}
]}
```

### 2. Parabola, derivative and tangent at x = 1

```json
{"items":[
  {"kind":"polynomial","coefficients":[0,0,1],"points":[[-1,0],[2,0]]},
  {"kind":"curve","expr":"2x","domain":[-1,2],"dashed":true},
  {"kind":"line","points":[[0,-1],[2,3]],"color":"blue"},
  {"kind":"dot","points":[[1,1]],"label":"P"}
]}
```

### 3. Piece endpoints and a hollow dot

```json
{"items":[
  {"kind":"piecewise","pieces":[
    {"expr":"x+2","domain":[-2,0],"openRight":true},
    {"expr":"x^2","domain":[0,2],"openLeft":false}
  ]},
  {"kind":"dot","points":[[0,1]],"hollow":true}
]}
```

### 4. Ellipse and auxiliary radii

```json
{"equalAspect":true,"items":[
  {"kind":"curve","expr":"2*sqrt(1-x^2/9)","domain":[-3,3]},
  {"kind":"curve","expr":"-2*sqrt(1-x^2/9)","domain":[-3,3]},
  {"kind":"line","points":[[-3,0],[0,0],[0,2]],"dashed":true}
]}
```

### 5. Triangle and projected square pyramid

```json
{"items":[
  {"kind":"polygon","points":[[-4,0],[-1,0],[-3,3]],"fillOpacity":0},
  {"kind":"line","points":[[0,0],[4,0],[5,1],[2.5,4],[0,0]]},
  {"kind":"line","points":[[2.5,4],[4,0]]},
  {"kind":"line","points":[[0,0],[1,1],[5,1]],"dashed":true},
  {"kind":"line","points":[[1,1],[2.5,4]],"dashed":true}
]}
```

### 6. Progressive construction

```json
{"items":[],"steps":[
  {"label":"ABC","items":[{"kind":"polygon","points":[[0,0],[4,0],[1,3]],"fillOpacity":0}]},
  {"label":"AH","items":[{"kind":"line","points":[[1,3],[1,0]],"dashed":true}]},
  {"label":"AM","items":[{"kind":"line","points":[[1,3],[2,0]],"color":"blue"}]}
]}
```

### 7. Shaded region x ≥ 0, y ≥ 0, x + y ≤ 3

```json
{"axes":true,"items":[
  {"kind":"region","points":[[0,0],[3,0],[0,3]],"color":"green","fillOpacity":0.25}
]}
```
