# [Simulation](@id Simulation1)

The simulation API separates four jobs: construct a model, advance it, collect
selected values, and compare those values with observations.

| Function | Main role | Result |
|---|---|---|
| `instance` | construct and initialize one model | a mutable system instance |
| `simulate` | construct fresh instances and run them | one `DataFrame`, or one per layout |
| `simulate!` | continue an existing instance | one `DataFrame`, or one per layout |
| `evaluate` | join observations and estimates and calculate metrics | one number or a tuple |
| `calibrate` | search parameter bounds against those metrics | a `Config` or Pareto frontier |

For a first simulation, read [Model Execution](@ref
model-execution) and [Run Simulations and Shape Output](@ref
simulation-workflow). This page records the complete public call patterns and
the less common options exercised by the test suite.

## Construct one model with `instance`

```julia
instance(SystemType;
    config = (),
    options = (),
    seed = nothing,
)
```

`instance` normalizes `config`, calls the generated system constructor, and
runs the initialization update. It returns the model itself, not a table.

- `config` supplies values declared as parameters.
- `options` is a named tuple of constructor resources, typically for `extern`
  or `override` declarations that are not ordinary parameters.
- `seed` initializes Julia's random generator before configuration values are
  sampled and before the system is constructed.

Prefer a system type as a configuration key when it is in scope. Type keys
check parameter names and convert compatible units immediately. Symbol or
string keys remain useful when loading configuration before the system package,
but validation is then deferred until construction.

## [Advance one update with `update!`](@id manual-update)

```julia
update!(instance)
```

One call performs one generated Cropbox update cycle in dependency order. It
is useful in tests and tightly controlled interactive code:

```julia
s = instance(Model; config)
update!(s)
value(s.context.clock.time)
```

For normal runs, prefer `simulate` or `simulate!`; they also handle stopping,
snapshots, callbacks, output selection, and progress. Do not manually update an
instance while a simulation callback is traversing the same instance.

`update!` is also an internal extension point with stage arguments, and Cropbox
uses the same exported name for updating a plot's option store. Those methods
are implementation-facing; model code should normally call the one-argument
system form or the documented `visualize!` function.

## Run fresh models with `simulate`

```julia
simulate(SystemType; keywords...) -> DataFrame
simulate(SystemType, layout; keywords...) -> Vector{DataFrame}
simulate(SystemType, layout, configs; keywords...) -> Vector{DataFrame}
simulate(; system = SystemType, keywords...) -> DataFrame
simulate(f, SystemType, ...; keywords...) -> DataFrame
```

The last positional callback form is do-block syntax for `snatch`:

```julia
simulate(Model; stop = 10u"d") do rows, model
    rows[1][:count] = length(model.organs')
end
```

With no `stop`, `snap`, `snatch`, or `callback`, `simulate` returns the
initialized snapshot and performs no time-step update. This fast snapshot form
is useful for static response models and parameter grids.

### Construction keywords

| Keyword | Default | Meaning |
|---|---:|---|
| `config` | `()` | one configuration, or a shared base for `configs` |
| `configs` | `[]` | scenario patches or complete configurations |
| `parameters` | `()` | a compact parameter sweep with automatic metadata |
| `options` | `()` | named constructor resources passed to every instance |
| `seed` | `0` | start each fresh simulation at this seed; `nothing` uses the current random stream |

When both `config` and `configs` are present, Cropbox merges the shared
`config` into every entry of `configs`, with the scenario entry taking
precedence. `parameters` is a convenience sweep: Cropbox expands its iterable
values and adds the selected parameter values as metadata. Do not combine
nonempty `parameters` and `configs`; construct the configurations explicitly
when a design needs both.

```julia
simulate(ResponseModel;
    config = Clock => :step => 1u"d",
    parameters = ResponseModel => :temperature => 5:5:30,
    target = :rate,
)
```

Batch runs may use Julia threads. Keep callbacks free of unsynchronized writes
to shared state. By default all scenarios start at the same seed. For distinct,
repeatable replicates, use a different seed per run, such as
`[simulate(Model; seed = i, stop = 10u"d") for i in 1:4]`.

With a single entry, `configs = [c]` runs like `config = c` and propagates
the original model error. With several entries, each run is attempted once.
If any fail, `simulate` raises one error listing their `configs[i]` indices
and causes in input order, without dumping configurations or returning partial results.

## Output layout

A simple call supplies one layout through keywords:

```julia
simulate(Model;
    base = nothing,
    index = :time => "context.clock.time",
    target = [:LAI, :biomass],
    meta = [:Treatment, :replicate => 1],
    stop = 100u"d",
)
```

| Keyword | Default | Meaning |
|---|---:|---|
| `base` | `nothing` (root) | where to start reading `index` and `target`: the root, a subsystem, or each child of a bundle |
| `index` | clock time | columns that identify output rows |
| `target` | simple values at the selected base | model values to collect |
| `meta` | none | configuration values or constants copied to every row |

Selectors accept:

- a symbol such as `:LAI`;
- a string path such as `"calendar.date"`;
- a renamed pair such as `:date => "calendar.date"`;
- a tuple or vector of selectors;
- `"*"` for root fields or `"soil.*"` for one nested system's fields.

The left side of a pair is the output column and the right side is the model
path. Explicit targets make downstream code stable when a model later gains
new variables. Wildcards are best reserved for inspection.

An explicitly named variable in `index` or `target` must exist in the selected
`base` when the output layout is created; otherwise an `ArgumentError` is raised.
For a bundle, the same selectors are resolved and checked for each child at
each saved snapshot. An empty bundle contributes no rows.
Default selections and wildcard expansion keep omitting unavailable fields.
A target may also repeat an existing index column, such as the default `:time`.
Wildcards are standalone selectors and cannot be renamed with a pair.

Explicit selectors may reuse an output column only for the same variable;
aliases and equivalent symbol/string paths are allowed. Mapping the same column
to different variables raises an `ArgumentError`, even if their values match.
Automatic selections and wildcard expansion retain their existing behavior.

Only simple scalar output is collected automatically: numbers, symbols,
strings, and date/time values. Arrays, dictionaries, tuples, DataFrames, and
nested systems are omitted. Add a scalar summary declaration or use `snatch`
for those objects.

`meta=:Treatment` copies every configured entry under that system name.
`meta=(:Treatment, :replicate => 1)` combines configured values with an
explicit constant column. Metadata comes from configuration, not from the
current state of a changing model variable. Use names distinct from `index`
and `target`: metadata is written last, so `meta = :time => 1` would replace
the clock times in every output row. Use `:replicate => 1` for a run label instead.

### Several layouts in one run

Pass a vector of named tuples when different tables should be collected from
the same update sequence:

```julia
layout = [
    (index = :time, target = [:LAI, :biomass]),
    (base = :soil, index = :depth, target = [:water, :root_length]),
    (target = :mature, meta = (:site => "A",)),
]

tables = simulate(Model, layout; config, stop = :finished)
```

Each layout may contain `base`, `index`, `target`, and `meta`; omitted entries
use the same defaults as a simple call. The result order matches the layout
order. With a separate positional `configs` vector, each returned table
combines the corresponding layout across all scenarios.

## Stop and snapshot conditions

`stop` determines how long the model advances. It accepts:

| Form | Meaning |
|---|---|
| integer or real number | that many update calls |
| time quantity | enough updates to reach or pass the duration, using `Clock.step` |
| symbol or string | read a numeric, time, or Boolean model variable |
| function `model -> value` | calculate the same kinds of condition |
| Boolean model condition | keep updating until it becomes true |

A numeric stop is interpreted once as an update count. A Boolean stop is tested
before every update. If the stop threshold is already true after
initialization, no update is made.

`snap` decides which initialized or updated states become output rows:

| Form | Meaning |
|---|---|
| `nothing` | save every state |
| time quantity | save at elapsed-time multiples measured from `Clock.init` |
| symbol or string | save when that model value is true |
| function `model -> Bool` | save when the callback is true |

`Clock.step` still controls every numerical update. `snap=1u"d"` does not turn
an hourly model into a daily model; it only keeps every 24th hourly state. The
initialized state is included whenever the snapshot condition is true, so a
run with `stop=10` normally has 11 rows.

## Custom snapshot processing

`snatch(rows, model)` runs for every saved state. `rows` contains one extracted
row per matching base-system item and may be edited, extended, or emptied.
This is the intended extension point for dynamic structures such as root
architectures.

`callback(model, simulation_layout)` runs after a saved state has been
processed. The second argument is Cropbox's internal simulation accumulator.
Its `layout` holds the original request; `index` and `target` map output column
names to the model paths resolved so far.
It is lower level and more sensitive to implementation changes than `snatch`;
prefer `snatch` unless coordination with the accumulator is necessary. The
current callback path runs after updated snapshots, not after the initial
snapshot; `snatch` receives both initial and updated snapshots.

Supplying either callback disables the fastest column-oriented collection
path. That is normally insignificant for complex callback work, but it matters
for large scalar-only sweeps.

## Output formatting

| Keyword | Default | Meaning |
|---|---:|---|
| `nounit` | `false` | strip units from returned columns |
| `long` | `false` | stack target columns into variable/value rows |
| `verbose` | `true` | show a progress display |

`nounit=true` changes only the returned table. Model calculations remain
unit-aware. Long format preserves index columns, stacks all remaining columns,
and sorts by the index. Request it only when a plotting or statistics workflow
needs tidy long data, since it can greatly increase the row count.

## Continue one model with `simulate!`

```julia
simulate!(instance; layout_keywords..., run_keywords...) -> DataFrame
simulate!(instance, layout; run_keywords...) -> Vector{DataFrame}
simulate!(f, instance, ...; run_keywords...) -> DataFrame
```

`simulate!` continues the exact instance passed to it. It accepts output,
stop/snapshot, callback, and formatting keywords, but not a new `config`,
`options`, or `seed`. Use it for deliberate staged runs or manual management;
use `simulate(SystemType, ...)` for independent treatments and replicates.

```julia
s = instance(Model; config, seed = 1)
first_stage = simulate!(s; stop = :emerged, target = :biomass)
second_stage = simulate!(s; stop = :mature, target = :biomass)
```

The second stop is evaluated from the already advanced state. The two returned
tables are separate. Each call saves its current state first when the snapshot
condition is true, so the stage boundary can appear in both tables.

## Compare data with `evaluate`

```julia
evaluate(observations, estimates;
    index = nothing,
    target,
    metric = :rmse,
    warn = true,
)

evaluate(SystemType, observations;
    config = (), configs = [],
    base = nothing, index = nothing,
    target,
    metric = :rmse,
    warn = true,
    simulation_keywords...,
)
```

Omit `index` or pass `index = nothing` to match the observations' `time`
column to the estimates' `time` column or, for a live model, to `context.clock.time`.
On a model, an explicit `index = :time` selects a variable named `time`, not the clock path.
For two tables, `target=:observed => :estimated` maps different column names.
For a score per model, evaluate each estimate group separately:
`[evaluate(obs, g; index = :year, target = :y) for g in groupby(est, :model)]`.
For a system, the same name is assumed unless a pair is supplied. Multiple
targets return a tuple in target order. For observations of a subsystem,
`evaluate` and `calibrate` match its index and read its targets using the
[same layout as `simulate`](@ref subsystem-observations).

Cropbox normalizes compatible index units and inner-joins rows on the index.
Rows missing any requested observation target are omitted; the two-table form
also omits missing estimates. An `ArgumentError` is raised if no complete matching rows remain.
Rows are matched by index, not by position. With `warn = true`, one warning
reports how many complete observations matched and how many pairs were scored
if observations are missing from the comparison or one observation matches
multiple estimates in the same table or run. Each pair still contributes to
the score. Matching the same observation once in each configuration is intentional;
so is comparing several plants to one prediction. To give every sampling day
equal weight instead, [average the observations first](@ref evaluation-repeated-observations).
Set `warn = false` to silence the warning without changing the score or empty-match errors.

Both evaluation forms support the following metrics:

| Symbol | Metric | Result scale |
|---|---|---|
| `:rmse` | root mean square error | target unit |
| `:nrmse` | RMSE divided by observation mean | dimensionless |
| `:rmspe` | root mean square percentage error | dimensionless |
| `:mae` | mean absolute error | target unit |
| `:mape` | mean absolute percentage error | dimensionless |
| `:ef` | Nash–Sutcliffe efficiency | dimensionless |
| `:dr` | refined index of agreement | dimensionless |

`metric` may also be a function `(estimate, observation) -> score`, receiving
two vectors in that order in either evaluation form. Relative metrics need
special care near zero. Efficiency metrics need enough variation in the
observations to define their denominator. Error metrics are better when lower;
`:ef` and `:dr` are better when higher, with a perfect match scoring one.

When evaluating several configurations, residuals are combined across their
matching rows before one score per target is calculated. Give environment or
treatment columns in `index` when otherwise identical dates must remain
distinct.

## Search parameters with `calibrate`

```julia
calibrate(SystemType, observations;
    config = (), configs = nothing, match = nothing,
    base = nothing, index = nothing, target, meta = nothing,
    parameters,
    metric = :rmse,
    weight = nothing,
    pareto = false,
    optim = (),
    seed = 0,
    warn = true,
    simulation_keywords...,
)
```

`parameters` has the shape of a configuration, but each value is a two-value
search bound:

```julia
parameters = Model => (
    base_temperature = (-5, 15),
    thermal_requirement = (100, 2000),
)
```

Plain bounds inherit the unit declared by each parameter and are converted
before optimization. This is usually the clearest form. When explicit units
are needed, put them on the values (for example
`(-5u"°C", 15u"°C")`) or multiply a vector such as
`[0, 2]u"yr^-1"`; `(0, 2)u"yr^-1"` is not valid Julia syntax. The result is a
`Config` containing the selected values in model units.

`calibrate` and `analyze` check parameter definitions against declared child
systems and mixins. A misspelled parameter, ambiguous system name, or system
outside a fully known hierarchy is an error. The key `:0` selects the root.
Abstract child types also admit their loaded subtypes and mixins; untyped `produce`
needs a resolvable type or qualified name (`Child => :rate => (0, 1)` or
`Symbol("MyModels.Child") => :rate => (0, 1)`). Dynamic matches warn once before
searching: the child may never be created or affect the result.

Cropbox uses
[BlackBoxOptim.jl](https://github.com/robertfeldt/BlackBoxOptim.jl)
differential-evolution methods. `optim` is a named tuple forwarded to
`bboptimize`; Cropbox defaults are `MaxSteps=5000` and `TraceInterval=10`.

Calibration always minimizes the supplied objective. Error metrics such as
`:rmse` and `:mae` can be used directly. Do not pass the higher-is-better `:ef`
or `:dr` unchanged: minimizing them searches in the wrong direction. A custom
objective also receives `(estimate, observation)` vectors and must return a
lower value for a better fit. For example, `1 - efficiency` converts an
efficiency score to a loss.

With several configurations, Cropbox calculates a metric separately for each
configuration and sums those scores for each target. This differs from
`evaluate(...; configs)`, which pools matching rows before calculating the
metric. A sum of site-year RMSE values is not a pooled RMSE, especially when
site-years have different numbers of observations. Check which objective fits
the study before calibrating.

To fit one parameter set across experiments, pass their observation tables
in the same order as their base configurations:

```julia
p = calibrate(Model, [obs1, obs2]; configs = [c1, c2], target = :height, stop = 60, parameters)
```

Each run matches only its own table: sampling times may overlap or differ,
and no experiment ID is needed in the model or in `index`. Use `config = c`
instead of `configs` for repeated experiments with the same setup, or omit it
to use model defaults. Without `match`, a single table with a vector of
`configs` is still shared across runs.

If observations from several sites are stacked in one table, keep the same
configuration vector and label each experiment in its configuration:

```julia
north = @config (c1, :Trial => (site = "north", year = 2025))
south = @config (c2, :Trial => (site = "south", year = 2025))
configs = [north, south]
p = calibrate(Model, obs; configs, match = :Trial => [:site, :year],
    target = :height, stop = 60, parameters)
```

`match` pairs experiments: it reads the named columns from the observations
and their values from the named config section. Rows for `("south", 2025)` go
only to `south`, even if both sites were sampled on the same dates. `index`
then matches rows *within* that experiment. The labels do not have to be
model variables. They are not added to the simulated output; use `meta`
separately if you want extra output columns.

Use `match = :Trial => :site` for one column. If the input is already
`groupby(obs, [:site, :year])`, the columns are known: pass `match = :Trial`
with `configs`, or omit `match` to use one shared `config` or model defaults.
Missing labels, duplicate configuration keys and groups without a counterpart
are errors before the search starts.

Rows missing any requested observation target are omitted before the search.
Candidates with no matching output receive an infinite penalty. If no finite
result is found, calibration raises an `ArgumentError` instead of returning
an unvalidated configuration. This does not change an explicit `snap` condition.
Partial matching warns once per search, reporting coverage for the first finite
candidate with incomplete coverage, not necessarily the final solution.
Check coverage for each experiment with `evaluate` using its table and the
fitted parameters overlaid on its base configuration.
Use `warn = false` to suppress this warning across repeated calibration calls;
this is independent of simulation `verbose` and optimizer `TraceMode`.

With one target, calibration minimizes that target's objective. With several
targets, it uses a multi-objective method. `weight` changes how a single
compromise is chosen from objective values. `pareto=true` returns an ordered
mapping from objective tuples to configurations along the Pareto frontier
instead of one `Config`.

Local or gradient-based methods are not selected through `calibrate`. When they
are appropriate, construct and test an explicit objective with `evaluate` and
pass it to an optimization package such as
[Optim.jl](https://github.com/JuliaNLSolvers/Optim.jl).

Do not pass nonempty `config` and `configs` together to `evaluate` or
`calibrate`. Make each entry of `configs` complete. When sharing an ungrouped
table, include environment-identifying columns in `index`. See [Evaluate and
Calibrate Models](@ref evaluation-tutorial) for validation splits, residual
checks, and reporting practice.

### [Model sampling and the calibration seed](@id calibration-seeds)

The optimizer tries candidate parameter values and compares their predictions
with observations. This is separate from randomness inside the model: for
example, each new root samples its own elongation rate from `(6.0 ± 0.6)u"cm/d"`.

| `seed` | `simulate` | `calibrate` |
|:-----|:----------|:------|
| Omitted or `0` | Start each run at 0. | Start the search once at 0 and each candidate's simulation at 0. |
| Another integer | Start each run at that seed. | Use that seed for the search and for each candidate and configuration. |
| `nothing` | Continue drawing from the current random stream. | Use the caller's random stream for the search and draw fresh model seeds in configuration order. |

An integer seed reproduces the sequence of candidate evaluations for the same
inputs, package versions and evaluation budget. Roots within one plant still
draw different traits: the seed restarts the whole simulation, not each root.
Changing a model parameter can still change the architecture. Previously, omitting
`seed` left simulation draws unfixed and set only the optimizer to zero. To keep
the old unseeded simulation behavior, pass `seed = nothing`. A stochastic fit can
also change under the new default.

With either function, an integer seed leaves the caller's random stream unchanged.
To replay a sequence of runs with fresh draws, call `Random.seed!(42)` once and
pass `seed = nothing` to each call. Lower-level `instance` still defaults to
`seed = nothing`; `simulate!` continues an existing instance without reseeding.

There is no separate optimizer seed: changing `seed` on a stochastic model
changes both sources of variation. A fit does not average each candidate's
score over replicate seeds. To check biological variation **after fitting**,
keep the fitted configuration fixed and vary only `simulate`'s seed, as in
the [CropRootBox replicate example](@ref croprootbox-tutorial).

## API docstrings

```@docs
instance
simulate
simulate!
evaluate
calibrate
```
