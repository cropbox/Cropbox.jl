using DataStructures: OrderedDict
using DataFrames: DataFrame
using Dates: AbstractTime

struct Simulation
    layout::NamedTuple
    index::OrderedDict{Symbol,Any}
    target::OrderedDict{Symbol,Any}
    mapping::OrderedDict{Symbol,Any}
    meta::OrderedDict{Symbol,Any}
    result::Vector{OrderedDict{Symbol,Any}}
end

simulation(s::System; config=(), base=nothing, index=nothing, target=nothing, meta=nothing) = begin
    layout = (; base, index, target, meta)
    I, T = simulationcolumns(s[base], layout)
    M = parsemeta(meta, s.context.config)
    Simulation(layout, I, T, merge(I, T), M, Vector{OrderedDict{Symbol,Any}}())
end

parsesimulationkey(p::Pair, s; wildcard = true) = [p]
parsesimulationkey(a::Symbol, s; wildcard = true) = [a => a]
parsesimulationkey(a::String, s; wildcard = true) = [Symbol(a) => a]
parsesimulationkey(a::String, s::System; wildcard = true) = begin
    A = split(a, '.')
    # support wildcard names (i.e. "s.*" expands to ["s.a", "s.b", ...])
    if A[end] == "*"
        wildcard || return []
        a0 = join(A[1:end-1], '.')
        ss = s[a0]
        p(n) = let k = join(filter!(!isempty, [a0, string(n)]), '.')
            Symbol(k) => k
        end
        [p(n) for n in fieldnamesunique(ss)]
    else
        [Symbol(a) => a]
    end
end
parsesimulationkey(a::Vector, s; wildcard = true) = parsesimulationkey.(a, Ref(s); wildcard) |> Iterators.flatten |> collect

parsesimulation(a::Vector, s) = OrderedDict(parsesimulationkey.(a, Ref(s)) |> Iterators.flatten)
parsesimulation(a::Tuple, s) = parsesimulation(collect(a), s)
parsesimulation(::Tuple{}, s) = parsesimulation([], s)
parsesimulation(::Missing, s) = parsesimulation([], s)
parsesimulation(a, s) = parsesimulation([a], s)

parseindex(::Nothing, s) = parsesimulation(:time => "context.clock.time", s)
parseindex(::Nothing, df::AbstractDataFrame) = parsesimulation(:time, df)
parseindex(I, s) = parsesimulation(I, s)

parsetarget(::Nothing, s) = parsesimulation("*", s)
parsetarget(T, s) = parsesimulation(T, s)

filtersimulationdict(m::OrderedDict, s::System) = filter(m) do (k, v); hasproperty(s, v) end

simulationcolumns(s::System, layout) = begin
    (; index, target) = layout
    #HACK: ignore unavailable properties (i.e. handle default :time in target)
    I = filtersimulationdict(parseindex(index, s), s)
    T = filtersimulationdict(parsetarget(target, s), s)
    checksimulationkeys(s, I, index, target)
    I, T
end
simulationcolumns(::Bundle, layout) = ntuple(_ -> OrderedDict{Symbol,Any}(), 2)

childmapping!(m::Simulation, child::System) = begin
    I, T = simulationcolumns(child, m.layout)
    mapping = merge(I, T)
    merge!(m.index, I)
    merge!(m.target, T)
    merge!(m.mapping, mapping)
    # siblings may have different columns; read only this child's mapping
    mapping
end

checksimulationkeys(s::System, I, index, target) = begin
    M = Dict{Symbol,Any}()
    for (a, columns) in ((index, nothing), (target, I))
        (isnothing(a) || ismissing(a) || a === ()) && continue
        for (k, v) in parsesimulationkey(a isa Tuple ? collect(a) : a, s; wildcard = false)
            k = Symbol(k)
            if !hasproperty(s, v)
                !isnothing(columns) && string(k) == string(v) && haskey(columns, k) ||
                    throw(ArgumentError("simulation variable $(repr(v)) not found in $(namefor(s))"))
                v = columns[k]
            end
            if haskey(M, k) && normalizesimulationkey(s, M[k]) != normalizesimulationkey(s, v)
                throw(ArgumentError("conflicting simulation output $(repr(k)): $(repr(M[k])) and $(repr(v))"))
            end
            M[k] = v
        end
    end
end

normalizesimulationkey(s::System, k) = begin
    P = split(string(k), '.')
    for i in eachindex(P)
        t = i == 1 ? s : s[join(P[1:i-1], '.')]
        t isa System || continue
        A = Dict(a => n for (n, a) in fieldnamesalias(t))
        P[i] = replace(P[i], r"[^\[\]]+" => p -> string(get(A, Symbol(p), Symbol(p))))
    end
    join(P, '.')
end

extract(s::System, m::Simulation) = begin
    sb = s[m.layout.base]
    sb isa Bundle ? extract(sb, m) : extract(sb, m.mapping)
end
extract(s::System, m::OrderedDict) = begin
    K = keys(m)
    V = (value(s[k]) for k in values(m))
    #HACK: Any -- prevent type promotion with NoUnits
    d = OrderedDict{Symbol,Any}(zip(K, V))
    filter!(p -> extractable(s, p), d)
    [d]
end
extract(b::Bundle, m::Simulation) = begin
    rows = (extract(child, childmapping!(m, child)) for child in collect(b))
    collect(Iterators.flatten(rows))
end
extractable(s::System, p) = begin
    # only pick up variables of simple types by default
    p[2] isa Union{Number,Symbol,AbstractString,AbstractTime}
end

parsemetadata(p::Pair, c) = p
parsemetadata(a::Symbol, c) = c[a]
parsemetadata(a::String, c) = c[Symbol(a)]
#HACK: support nested meta keyword list
parsemetadata(::Nothing, c) = ()
parsemetadata(a, c) = parsemeta(a, c)
parsemeta(a::Vector, c) = merge(parsemeta(nothing, c), OrderedDict.(parsemetadata.(a, Ref(c)))...)
parsemeta(a::Tuple, c) = parsemeta(collect(a), c)
parsemeta(a, c) = parsemeta([a], c)
parsemeta(::Nothing, c) = OrderedDict()

update!(m::Simulation, s::System, snatch!) = begin
    D = extract(s, m)
    snatch!(D, s)
    !isempty(D) && append!(m.result, D)
end

format!(m::Simulation; nounit=false, long=false) = begin
    r = DataFrame(DataFrames.Tables.dictcolumntable(m.result), copycols=false)
    for (k, v) in m.meta
        r[!, k] .= v 
    end
    if nounit
        r = deunitfy.(r)
    end
    if long && !isempty(r)
        i = collect(keys(m.index))
        t = setdiff(propertynames(r), i)
        r = DataFrames.stack(r, t, i)
        r = sort!(r, i)
    end
    r
end

using ProgressMeter: Progress, ProgressUnknown, ProgressMeter
const barglyphs = ProgressMeter.BarGlyphs("[=> ]")
progress!(s::System, M::Vector{Simulation}; stop=nothing, snap=nothing, snatch=nothing, callback=nothing, verbose=true, kwargs...) = begin
    probe(a::Union{Symbol,String}) = s -> s[a]'
    probe(a::Function) = s -> a(s)
    probe(a) = s -> a

    stopprobe(::Nothing) = probe(0)
    stopprobe(a) = probe(a)

    snapprobe(::Nothing) = probe(true)
    snapprobe(a::Quantity) = s -> let c = s.context.clock; (c.time' - c.init') % a |> iszero end
    snapprobe(a) = probe(a)

    clocktimeinput(v::Quantity) = convertvalue(typeof(value(s.context.clock.time)), v)
    clocktimeinput(v) = v
    stop = stopprobe(clocktimeinput(stop))
    snap = snapprobe(clocktimeinput(snap))
    snatch = isnothing(snatch) ? (D, s) -> nothing : snatch
    callback = isnothing(callback) ? (s, m) -> nothing : callback

    count(v::Number) = v
    count(v::Quantity) = ceil(Int, v / s.context.clock.step')
    count(v::Bool) = nothing
    count(v) = error("unrecognized stop condition: $v")
    n = count(stop(s))

    dt = verbose ? 1 : Inf
    showspeed = true
    if n isa Number
        p = Progress(n; dt, barglyphs, showspeed)
        check = s -> p.counter < p.n
    else
        p = ProgressUnknown(; dt, desc="Iterations:", showspeed)
        check = s -> !stop(s)
    end

    snap(s) && update!.(M, s, snatch)
    while check(s)
        update!(s)
        snap(s) && for m in M
            update!(m, s, snatch)
            callback(s, m)
        end
        ProgressMeter.next!(p)
    end
    ProgressMeter.finish!(p)
    format!.(M; kwargs...)
end

"""
    simulate!([f,] s[, layout]; <keyword arguments>) -> DataFrame

Run simulations with an existing instance of system `s`. The instance is altered by internal updates for running simulations.

See also: [`simulate`](@ref)
"""
simulate!(s::System; base=nothing, index=nothing, target=nothing, meta=nothing, kwargs...) = begin
    simulate!(s, [(; base, index, target, meta)]; kwargs...) |> only
end
simulate!(s::System, layout::Vector; kwargs...) = begin
    M = [simulation(s; l...) for l in layout]
    progress!(s, M; kwargs...)
end
simulate!(f::Function, s::System, args...; kwargs...) = simulate!(s, args...; snatch=f, kwargs...)

"""
    simulate([f,] S[, layout, [configs]]; <keyword arguments>) -> DataFrame

Run simulations by making instance of system `S` with given configuration to generate an output in the form of DataFrame. `layout` contains a list of variables to be saved in the output. A layout of single simulation can be specified in the layout arguments placed as keyword arguments. `configs` contains a list of configurations for each run of simulation. Total number of simulation runs equals to the size of `configs`. For a single configuration, `config` keyword argument may be preferred. Optional callback function `f` allows do-block syntax to specify `snatch` argument for finer control of output format.

See also: [`instance`](@ref), [`@config`](@ref)

# Arguments
- `S::Type{<:System}`: type of system to be simulated.
- `layout::Vector`: list of output layout definition in a named tuple `(; base, index, target, meta)`.
- `configs::Vector`: list of configurations for defining multiple runs of simluations.

# Keyword Arguments
## Layout
- `base=nothing`: base system where `index` and `target` are populated; default falls back to the instance of `S`.
- `index=nothing`: variables to construct index columns of the output; default falls back to `context.clock.time`.
- `target=nothing`: variables to construct non-index columns of the output; default includes most variables in the root instance.
- `meta=nothing`: name of systems in the configuration to be included in the output as metadata.

## Configuration
- `config=()`: a single configuration for the system, or a base for multiple configurations (when used with `configs`).
- `configs=[]`: multiple configurations for the system.
- `seed=0`: start each fresh simulation with this seed. Pass `nothing` to draw from the current random stream instead.

## Progress
- `stop=nothing`: condition checked before calling updates for the instance; default stops with no update.
- `snap=nothing`: condition checked to decide if a snapshot of current update is saved in the output; default snaps all updates.
- `snatch=nothing`: callback for modifying intermediate output; list of DataFrame `D` collected from current update and the instance of system `s` are provided.
- `verbose=true`: shows a progress bar.

## Format
- `nounit=false`: remove units from the output.
- `long=false`: convert output table from wide to long format.

# Examples
```julia-repl
julia> @system S(Controller) begin
           a => 1 ~ preserve(parameter)
           b(a) ~ accumulate
       end;

julia> simulate(S; stop=1)
2×3 DataFrame
 Row │ time       a        b
     │ Quantity…  Float64  Float64
─────┼─────────────────────────────
   1 │    0.0 hr      1.0      0.0
   2 │    1.0 hr      1.0      1.0
```
"""
simulate(; system, kw...) = simulate(system; kw...)
simulate(S::Type{<:System}; base=nothing, index=nothing, target=nothing, meta=nothing, kwargs...) = begin
    simulate(S, [(; base, index, target, meta)]; kwargs...) |> only
end
simulate(S::Type{<:System}, layout::Vector; config=(), configs=[], parameters=(), options=(), seed = 0, kwargs...) = begin
    if isempty(configs) && isempty(parameters)
        withseed(seed) do
            s = instance(S; config, options)
            simulate!(s, layout; kwargs...)
        end
    else
        if isempty(parameters)
            c = @config config + configs
            L = layout
        elseif isempty(configs)
            P = @config !parameters
            _P = codify.(P, :__manipulate__)
            c = @config(config + P + _P)
            #HACK: inject a meta keyword, assuming a single layout
            l = only(layout)
            L = [(; base=l.base, index=l.index, target=l.target, meta=(l.meta, :__manipulate__))]
        else
            throw(ArgumentError("configs and parameters cannot be used together"))
        end
        simulate(S, L, c; options, seed, kwargs...)
    end
end

simulate(S::Type{<:System}, layout::Vector, configs::Vector; verbose=true, kwargs...) = begin
    n = length(configs)
    if n == 1
        return simulate(S, layout; config = only(configs), verbose, kwargs...)
    end

    R = Vector{Vector{DataFrame}}(undef, n)
    E = Vector{Union{Nothing,String}}(nothing, n)
    dt = verbose ? 1 : Inf
    p = Progress(n; dt, barglyphs)
    Threads.@threads for i in 1:n
        try
            R[i] = simulate(S, layout; config = configs[i], verbose = false, kwargs...)
        catch e
            e isa InterruptException && rethrow()
            stack = current_exceptions(; backtrace = false)
            causes = (sprint(showerror, cause.exception) for cause in Iterators.reverse(stack))
            E[i] = "  configs[$i]: " * join(causes, "\n    caused by: ")
        end
        ProgressMeter.next!(p)
    end
    ProgressMeter.finish!(p)
    filter!(!isnothing, E)
    isempty(E) || error("simulation failed\n", join(E, '\n'))
    [vcat(r...) for r in eachrow(hcat(R...))]
end
simulate(f::Function, S::Type{<:System}, args...; kwargs...) = simulate(S, args...; snatch=f, kwargs...)

export simulate, simulate!
