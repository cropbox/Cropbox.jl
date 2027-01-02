using DataFrames

plotbounds(p) = begin
    haskey(p.opt, :axis) || return (p.opt[:xlim], p.opt[:ylim])
    r = p.opt[:axis].finallimits[]
    Tuple(zip(minimum(r), maximum(r)))
end

@testset "visualize" begin
    withenv("NJS_VERSION" => "test") do
        @test Cropbox.detectbackend(visualize([0, 1], [0, 1])) == :Makie
    end
    @test_throws ArgumentError visualize([0, 1], [0, 1]; backend = :Gadfly)

    @testset "column expressions" begin
        df = DataFrame(x = [1, 2], a = [2, 4], b = [1, 4])
        for backend in (:Makie, :UnicodePlots)
            p = visualize(df, :x, [:(a / b), :(a^-2)]; backend, kind = :line)
            @test p.opt[:Ys] == [[2.0, 1.0], [0.25, 0.0625]]
        end
    end

    @testset "classic fonts" begin
        p = visualize([0, 1], [0, 1]; backend = :Makie)
        ax = p.opt[:axis]
        fonts = Cropbox.Makie.theme(ax.scene, :fonts)
        @test Cropbox.Makie.to_font(fonts, :regular).family_name == "Noto Sans"
        @test Cropbox.Makie.to_font(fonts, :bold).style_name == "Bold"
        @test ax.xticklabelsize[] == ax.yticklabelsize[] == 10
        @test ax.xlabelsize[] == ax.ylabelsize[] == ax.titlesize[] == 12
    end

    @testset "$backend" for backend in (:Makie, :UnicodePlots)
        p = visualize([0, 4]u"hr", [0, 4]u"g"; kind = :line, name = "model", backend)
        @test visualize!(p, [0, 4]u"hr", [4, 0]u"g"; kind = :line, name = "reference") === p
        bounds = plotbounds(p)
        @test Cropbox.detectbackend(p) == backend
        for (kind, value) in ((:hline, 2000u"mg"), (:vline, 120u"minute"))
            @test visualize!(p, value; kind) === p
            @test p.opt[:Xs][end] == [2]
            @test plotbounds(p) == bounds
            @test_throws ArgumentError visualize(value; kind, backend)
        end
        @test_throws ArgumentError visualize!(p, [0, 4], [1, 3]; backend = backend == :Makie ? :UnicodePlots : :Makie)
        @test_throws ArgumentError visualize!(p, [0, 4], [1, 3]; linestyle = :unknown)
    end

    @testset "calendar reference lines" begin
        d = Cropbox.Dates.Date(2020, 4, 1)
        noon = Cropbox.Dates.DateTime(d) + Cropbox.Dates.Hour(12)
        z = Cropbox.TimeZones.ZonedDateTime(noon, tz"Asia/Seoul")
        p = visualize(DataFrame(date = [d, d + Cropbox.Dates.Day(2)], val = [1, 3]), :date, :val; backend = :Makie)
        ax = p.opt[:axis]
        for (t, expected) in ((d, d), (z, noon))
            visualize!(p, [t]; kind = :vline)
            @test only(last(ax.scene.plots)[1][]) == Cropbox.Makie.convert_dim_value(ax, 1, expected)
        end
        ax = visualize([d]; kind = :hline, xlim = (0, 1), backend = :Makie).opt[:axis]
        @test only(last(ax.scene.plots)[1][]) == Cropbox.Makie.convert_dim_value(ax, 2, d)
    end

    @testset "$kind legend redraw" for kind in (:hline, :vline)
        p = visualize([2]; backend = :Makie, kind, xlim = (0, 4), ylim = (0, 4), name = "Threshold")
        svg = MIME"image/svg+xml"()
        show(IOBuffer(), svg, p)
        visualize!(p, [1, 3], [3, 1]; kind = :line, name = "Series")
        @test occursin("<svg", repr(svg, p))
    end

    @testset "line style and legend position" begin
        pos = (0.1, -0.3)
        p = visualize([0, 4], [0, 4]; backend = :Makie, kind = :line, name = "model", legendpos = pos)
        keypos = p.opt[:key].layoutobservables.suggestedbbox[]
        visualize!(p, [0, 4], [4, 0]; kind = :line, name = "reference", linestyle = :dot)
        @test p.opt[:key].layoutobservables.suggestedbbox[] == keypos
        @test p.opt[:legendpos] == pos
        @test p.opt[:labels] == ["model", "reference"]
        @test p.opt[:axis].scene.plots[end].linestyle[].value == [0, 1, 3]
        @test occursin("<svg", repr(MIME"image/svg+xml"(), p))

        p = visualize([0, 4], [[0, 4], [4, 0]]; backend = :Makie, kind = :line, linestyle = [:solid, :dot])
        @test p.opt[:axis].scene.plots[1].linestyle[].value == [0]
        @test p.opt[:axis].scene.plots[2].linestyle[].value == [0, 1, 3]
        @test_throws ArgumentError visualize([0, 4], [[0, 4], [4, 0]]; linestyle = [:solid])

        p = visualize([0, 4], [0, 4]; backend=:UnicodePlots, kind=:line)
        @test_logs (:warn, r"renders line style dot as a solid line") visualize!(p, [0, 4], [4, 0]; kind=:line, linestyle=:dot)
    end

    @testset "UnicodePlots colors" for color in (:red, (255, 0, 0))
        p = visualize([0, 1], [0, 1]; backend = :UnicodePlots, color)
        @test visualize!(p, [0, 1], [1, 0]; color = 1) === p
        @test p.opt[:colors] == [color, color]
    end

    @testset "UnicodePlots scatterline" begin
        p = visualize([0, 1, 2], [0, 1, 0]; backend = :UnicodePlots, kind = :scatterline, name = "model")
        marker = string(Cropbox.UnicodePlots.char_marker(:circle))
        output = repr(MIME"text/plain"(), p[])
        @test occursin(marker, output)
        @test count("model", output) == 1
        @test p.opt[:names] == ["model"]
        @test visualize!(p, [0, 1, 2], [1, missing, 1]; kind = :scatterline) === p
        @test length(p.opt[:Ys]) == 2
        dates = [Cropbox.Dates.Date(2026, 1, d) for d in 1:3]
        q = visualize(dates, [0, 1, 0]; backend = :UnicodePlots, kind = :scatterline)
        @test occursin(marker, repr(MIME"text/plain"(), q[]))
    end

    @testset "single date" begin
        for t in (Cropbox.Dates.Date(2026, 1, 1), Cropbox.Dates.DateTime(2026, 1, 1))
            p = visualize(DataFrame(time = [t], y = [1]), :time, :y; backend = :Makie)
            xlim, _ = plotbounds(p)
            @test xlim[1] < xlim[2]
            @test occursin("<svg", repr(MIME"image/svg+xml"(), p))
            visualize!(p, [t + Cropbox.Dates.Day(2)], [2])
            xlim, _ = plotbounds(p)
            lasttime = Cropbox.Makie.convert_dim_value(p.opt[:axis], 1, t + Cropbox.Dates.Day(2))
            @test xlim[1] <= lasttime <= xlim[2]
            @test length(p.opt[:Xs]) == 2
            @test occursin("<svg", repr(MIME"image/svg+xml"(), p))
        end
    end

    @testset "numeric steps" for backend in (:Makie, :UnicodePlots)
        x = [0, 1, 2]
        series = (([2, 3, 20]u"°C", :step), ([2, 8, 20]u"°C", :line))
        for ((y, kind), (z, overlay)) in (series, reverse(series))
            p = visualize(x, y; kind, backend)
            @test visualize!(p, x, z; kind = overlay) === p
            @test isnothing(p.opt[:ycat]) && last(plotbounds(p))[2] >= 20
        end
        p = visualize(x, [2, 3, 20]; kind = :step, ycat = [2, 3, 20], backend)
        @test p.opt[:ycat] == [2, 3, 20]
    end

    @testset "UnicodePlots categories" begin
        p = visualize([0, 1], [:a, :b]; backend = :UnicodePlots, kind = :step, ycat = [:a, :b, :c])
        @test visualize!(p, [0, 1], [:b, :c]; kind = :step) === p
        @test p.opt[:ycat] == [:a, :b, :c]
        @test p.opt[:Ys] == [[1, 2], [2, 3]]
        @test_throws ArgumentError visualize!(p, [0, 1], [:a, :d]; kind = :step)
        @test length(p.opt[:Ys]) == 2

        df = DataFrame(x = [0, 1, 0, 1], y = [:a, :b, :b, :c], run = [1, 1, 2, 2])
        q = visualize(df, :x, :y; backend = :UnicodePlots, kind = :step, group = :run)
        @test q.opt[:ycat] == [:a, :b, :c]
        @test q.opt[:Ys] == [[1, 2], [2, 3]]
        @test occursin("c", repr(MIME"text/plain"(), q[]))
        @test visualize([0, 1], [false, false]; backend = :UnicodePlots, kind = :step).opt[:ycat] == [false, true]
        df.y = [2, 3, 8, 20]
        @test isnothing(visualize(df, :x, :y; backend = :UnicodePlots, kind = :step, group = :run).opt[:ycat])
    end

    @testset "UnicodePlots dates" for T in (Cropbox.Dates.Date, Cropbox.Dates.DateTime)
        X = [T(2026, 1, 1), T(2026, 1, 3)]
        p = visualize(DataFrame(time = X, y = [0, 2]), :time, :y; backend = :UnicodePlots)
        @test visualize!(p, [T(2026, 1, 2)], [1]) === p
        @test p.opt[:Xs] == [X, [T(2026, 1, 2)]]
        output = repr(MIME"text/plain"(), p[])
        @test all(t -> occursin(string(t), output), X)
    end

    @testset "constant and missing values" for backend in (:Makie, :UnicodePlots)
        for (Y, lim) in (([1.0, missing], (0, 2)), ([1.5, missing], (1, 2)),
            (Union{Missing,Float64}[missing, missing], (-1, 1)), ([1u"g", missing], (0, 2)))
            p = visualize([0, 1], Y; backend)
            if backend == :Makie
                _, ylim = plotbounds(p)
                @test all(isfinite, ylim)
                @test all(v -> ylim[1] <= v <= ylim[2], skipmissing(Cropbox.deunitfy(Y)))
            else
                @test p.opt[:ylim] == lim
            end
            @test isequal(coalesce.(p.opt[:Ys][1], NaN), coalesce.(Cropbox.deunitfy(Y), NaN))
            backend == :Makie && show(IOBuffer(), MIME"image/png"(), p)
        end
    end

    @testset "non-finite limits" begin
        @test Cropbox.findlim([NaN, -Inf, 1.5, Inf, missing]) == (1, 2)
        @test_throws ArgumentError Cropbox.findlim([NaN, Inf])
        obs = DataFrame(year = 2020:2022, doy = [20., 21., 22.]u"d")
        est = DataFrame(year = 2020:2022, doy = [20., NaN, 22.]u"d")
        unreached = DataFrame(year = 2020:2022, doy = fill(NaN*u"d", 3))
        for backend in (:Makie, :UnicodePlots)
            p = visualize(est, :year, :doy; backend, kind = :line)
            @test all(isfinite, last(plotbounds(p)))
            @test isequal(p.opt[:Ys][1], [20., NaN, 22.])
            backend == :UnicodePlots && @test allequal(p[].graphics.grid)
            backend == :Makie && show(IOBuffer(), MIME"image/png"(), p)

            q = visualize(obs, est, :doy; index = :year, backend)
            @test plotbounds(q) == ((20, 22), (20, 22))
            @test isequal(q.opt[:Ys][1], [20., NaN, 22.])
            @test all(isnan, visualize(obs, unreached, :doy; index = :year, backend).opt[:Ys][1])
            @test_throws ArgumentError visualize(unreached, unreached, :doy; index = :year, backend)
            backend == :Makie && show(IOBuffer(), MIME"image/png"(), q)

            p = visualize(unreached, :year, :doy; backend, ylim = (1, 366))
            @test last(plotbounds(p)) == (1, 366)
            @test all(isnan, p.opt[:Ys][1])
        end
        @test_throws ArgumentError visualize(unreached, :year, :doy; backend = :UnicodePlots)
        @test isequal(est.doy, [20., NaN, 22.]u"d")
    end

    @testset "series option lengths" begin
        @system VisualizeOptions(Controller) begin
            x => 1 ~ preserve(parameter)
            y(x) => 2x ~ track
            z(x) => 3x ~ track
        end
        df = DataFrame(x = [1, 2], y = [2, 4], z = [3, 6])
        systems = [VisualizeOptions, VisualizeOptions]
        maps = [(; system = S) for S in systems]
        group = VisualizeOptions => :x => [1, 2]
        @testset "$backend" for backend in (:Makie, :UnicodePlots)
            cases = (
                arrays = opts -> visualize(df.x, [df.y, df.z]; backend, opts...),
                dataframe = opts -> visualize(df, :x, [:y, :z]; backend, opts...),
                systems = opts -> visualize(systems, :x, :y; backend, opts...),
                grouped = opts -> visualize(VisualizeOptions, :x, :y; group, backend, opts...),
                overlay = opts -> visualize(df, systems, :x, :y; backend, opts...),
                comparison = opts -> visualize(df, df, [:y, :z]; index = :x, backend, opts...),
                model = opts -> visualize(df, VisualizeOptions, [:y, :z]; index = :x, backend, opts...),
                maps = opts -> visualize(df, maps, :y; index = :x, backend, opts...),
            )
            @testset "$name" for (name, f) in pairs(cases)
                for n in (0, 1, 3), opts in ((; names = fill("series", n)), (; colors = fill(:red, n)))
                    @test_throws ArgumentError f(opts)
                end
                @test length(f((; names = ["a", "b"], colors = [:red, :blue])).opt[:Ys]) ==
                    (name in (:comparison, :model, :maps, :overlay) ? 3 : 2)
            end
            p = visualize(VisualizeOptions, :x, :y; group, names = :x, backend)
            @test length(p.opt[:Ys]) == 2
            for opts in ((; names = ["short"]), (; colors = [:red]))
                @test_throws ArgumentError visualize!(p, df, :x, [:y, :z]; opts...)
                @test length(p.opt[:Ys]) == 2
            end
            @test_throws ArgumentError visualize(df.x, [df.y, df.z]; names = ["short"], legend = false, backend)
        end
    end

    @testset "grouped data" begin
        @system VisualizeGrowth(Controller) begin
            a => 0.05 ~ preserve(parameter)

            x(a, x) => a * x ~ accumulate(init = 1)
            y(x)    => 2x    ~ track
        end
        group = VisualizeGrowth => :a => [0.05, 0.1, 0.2]
        df = simulate(VisualizeGrowth; configs = @config(!group), stop = 20, verbose = false)
        df.site = fill("A", nrow(df))
        before = copy(df)
        @testset "$backend" for backend in (:Makie, :UnicodePlots)
            curves(y; kw...) = visualize(VisualizeGrowth, :time, y; group, stop = 20, kind = :line, backend, kw...)
            p = curves(:x)
            s = curves([:x])
            @test s.opt[:Ys] == p.opt[:Ys]
            @test s.opt[:names] == p.opt[:names]
            q = visualize(df, :time, :x; group = :a, kind = :line, backend)
            @test p.opt[:Ys] == q.opt[:Ys]
            @test plotbounds(p) == plotbounds(q)
            _, ylim = plotbounds(q)
            @test ylim[1] <= minimum(df.x) <= maximum(df.x) <= ylim[2]
            @test q.opt[:legend] == "a"
            @test q.opt[:names] == ["0.05", "0.1", "0.2"]
            @test visualize(df, :time, :x; group = :a, names = :a, backend).opt[:names] == q.opt[:names]
            r = visualize(view(df, :, :), :time, :x; group = [:site, :a], backend)
            @test r.opt[:Ys] == q.opt[:Ys]
            r = visualize(df, :time, [:x, :y]; group = "a", colors = [:red, :blue, :red, :blue, :red, :blue], backend)
            @test length(r.opt[:Ys]) == 6
            @test r.opt[:names] == ["0.05: x", "0.05: y", "0.1: x", "0.1: y", "0.2: x", "0.2: y"]
            s = curves([:x, :y]; panels = false)
            @test s.opt[:Ys] == r.opt[:Ys]
            @test s.opt[:names] == r.opt[:names]
            @test_throws ArgumentError curves([:x, :y]; colors = [:red, :blue])
            grid = curves([:x, :y])
            a, b = grid.opt[:panels]
            @test a.opt[:Ys] == p.opt[:Ys] && b.opt[:Ys] == r.opt[:Ys][2:2:end]
            @test a.opt[:names] == b.opt[:names] == p.opt[:names]
            @test a.opt[:colors] == b.opt[:colors]
            @test plotbounds(a) == plotbounds(b)
            @test last(plotbounds(a))[2] >= maximum(df.y)
            @test_throws ArgumentError visualize!(grid, [0, 1], [1, 2])
            byrate(y, col) = visualize(VisualizeGrowth, :time, y; xstep = group, group = col, stop = 20, backend)
            @test byrate(:x, :a).opt[:Ys] == p.opt[:Ys]
            @test byrate([:a, :x], :a).opt[:panels][2].opt[:Ys] == p.opt[:Ys]
            @test [q.opt[:Ys] for q in byrate([:x, :y], [:a]).opt[:panels]] == [a.opt[:Ys], b.opt[:Ys]]
            s = visualize(df, :time, [:x, :y]; group = :a, panels = true, xlim = (2, 12), ylim = (0, 30), backend)
            @test all(q -> plotbounds(q) == ((2, 12), (0, 30)), s.opt[:panels])
            mass = DataFrame(t = [2001, 2003], run = ["A", "A"], g = [0.01, 0.02]u"g", mg = [10, 20]u"mg", h = [0, 1]u"hr")
            u, v = visualize(mass, :t, [:g, :mg]; group = :run, panels = true, backend).opt[:panels]
            @test only(u.opt[:Ys]) ≈ only(v.opt[:Ys]) ≈ [0.01, 0.02]
            @test first(plotbounds(v)) == (2001, 2003)
            @test last(plotbounds(u))[2] < 0.1
            @test_throws ArgumentError visualize(mass, :t, [:g, :h]; group = :run, panels = true, backend)
            if backend == :Makie
                @test count(b -> b isa Cropbox.Makie.Legend, grid[].content) == 1
                @test a[] === b[] === grid[]
                Cropbox.Makie.xlims!(a.opt[:axis], 2, 4)
                @test first(plotbounds(b)) == (2, 4)
            else
                text(w) = sprint(show, MIME"text/plain"(), grid; context = :displaysize => (30, w))
                @test length(split(text(48), '\n')) > length(split(text(100), '\n'))
                @test maximum(textwidth, split(text(48), '\n')) <= 48
                @test count("0.05", text(100)) == 1
            end
            _, ylim = plotbounds(r)
            @test ylim[1] <= minimum(df.x) <= maximum(df.y) <= ylim[2]
            r = visualize(reverse(df), :time, :x; group = :a, ylim = (0, 10), backend)
            @test r.opt[:ylim] == (0, 10)
            @test_throws ArgumentError visualize(df, :time, :x; group = :a, names = ["short"], backend)
            @test_throws ArgumentError visualize(df[1:0, :], :time, :x; group = :a, backend)
            @test_throws ArgumentError visualize!(q, df, :time, :x; group = :a, colors = [:red])
            @test length(q.opt[:Ys]) == 3
            @test isequal(df, before)
            backend == :Makie && show(IOBuffer(), MIME"image/png"(), q)
        end
    end

    @testset "appended limits" begin
        p = visualize([0, 1]u"hr", [0, 1]u"g"; backend = :Makie)
        bounds = plotbounds(p)
        visualize!(p, 100u"g"; kind = :hline)
        @test plotbounds(p) == bounds
        @test visualize!(p, [0, 120]u"minute", [-1000, 5000]u"mg") === p
        xlim, ylim = plotbounds(p)
        @test xlim[1] <= 0 <= 2 <= xlim[2]
        @test ylim[1] <= -1 <= 5 <= ylim[2]
        @test p.opt[:axis].limits[] == (nothing, nothing)

        q = visualize([0, 1], [0, 1]; ylim = (0, 2), backend = :Makie)
        visualize!(q, [0, 3], [0, 10])
        @test last(plotbounds(q)) == (0, 2)
        @test first(plotbounds(q))[2] >= 3
        visualize!(q, [0, 4], [0, 20]; ylim = (0, 15))
        @test last(plotbounds(q)) == (0, 15)
        visualize!(q, [0, 2], [0, 30])
        @test last(plotbounds(q)) == (0, 15)
        @test first(plotbounds(q))[2] >= 4
    end

    @testset "stored estimates" begin
        @system VisualizeComparison(Controller) begin
            time => -1 ~ preserve(u"hr")

            rate => 1 ~ preserve(parameter, u"g/hr")
            a(rate) ~ accumulate(u"g")
            b(a) => 2a ~ track(u"g")
        end
        @testset "rate labels ($backend)" for backend in (:Makie, :UnicodePlots)
            group = :VisualizeComparison => :rate => [500.0, 1000.0]u"mg/hr"
            curves(y; kw...) = visualize(VisualizeComparison, :time, y; group, stop = 2, backend, kw...)
            p = curves(:a)
            @test p.opt[:legend] == "rate ($(u"g/hr"))"
            @test p.opt[:names] == ["0.5", "1.0"]
            @test all(q -> q.opt[:names] == ["0.5", "1.0"], curves([:a, :b]).opt[:panels])
            @test all(isempty, curves(:a; legend = false).opt[:names])
        end
        est = simulate(VisualizeComparison; target = [:a, :b], stop = 3, verbose = false)
        @test only(simulate(VisualizeComparison; index = :time, target = :a, verbose = false).time) == -1u"hr"
        obs = est[[4, 2, 1], :]
        obs.time = [180, 60, 0]u"minute"
        obs.a .+= 0.1u"g"
        obs.b .+= 0.2u"g"
        obs.note = fill("observed", 3)
        est.note = fill("estimated", 4)
        before = copy(obs), copy(est)
        points(p, i = 1) = sort(collect(zip(p.opt[:Xs][i], p.opt[:Ys][i])))

        @testset "$backend" for backend in (:Makie, :UnicodePlots)
            p = visualize(obs, est, :a; name = "saved", colors = [:red], backend)
            @test points(p) == [(0.1, 0), (1.1, 1), (3.1, 3)]
            @test p.opt[:kinds] == [:scatter, :line]
            @test p.opt[:colors][1] == :red
            @test p.opt[:xlim] == p.opt[:ylim] == (0, 4)
            @test p.opt[:Xs][end] == p.opt[:Ys][end] == [0, 4]
            q = visualize(obs, VisualizeComparison, :a; stop = 3, backend)
            @test points(q) == points(p)
            @test visualize!(p, obs, est, :a; index = nothing) === p
            @test points(p, 3) == points(p)
            q = visualize(view(obs, :, :), view(est, :, :), :a; index = :time, backend)
            @test points(q) == points(p)

            for source in (est, VisualizeComparison)
                opts = source isa DataFrame ? (; index = :time) : (; stop = 3)
                q = visualize(obs, source, [:a, :b]; colors = [:red, :blue], backend, opts...)
                @test points(q) == points(p)
                @test points(q, 2) == [(0.2, 0), (2.2, 2), (6.2, 6)]
                @test q.opt[:colors][1:2] == [:red, :blue]
            end

            renamed = rename(obs, :time => :hour, :a => :measured)
            q = visualize(renamed, est, "measured" => "a"; index = "hour" => "time", backend)
            @test points(q) == points(p)
            cfg = VisualizeComparison => :rate => 2
            maps = [(; system = VisualizeComparison), (; system = VisualizeComparison, config = cfg)]
            q = visualize(obs, maps, :a; index = :time => "context.clock.time",
                config = (), configs = [], stop = 3, backend)
            @test points(q) == points(p)
            @test points(q, 2) == [(0.1, 0), (1.1, 2), (3.1, 6)]
            for opts in ((; config = cfg), (; configs = [cfg]))
                @test_throws ArgumentError "config or configs cannot be used outside a model specification" visualize(
                    obs, maps, :a; stop = 3, backend, opts...)
            end

            o = DataFrame(id = [1, 1, 2], time = [1, 1, 1]u"hr", a = [10, 10, 20])
            e = DataFrame(id = [2, 1, 3], time = [60, 60, 60]u"minute", a = [21, 11, 31])
            q = visualize(o, e, :a; index = [:id, :time], backend)
            @test points(q) == [(10, 11), (10, 11), (20, 21)]
            @test_throws ArgumentError visualize(obs, est[1:0, :], :a; index = :time, backend)
            @test isequal((obs, est), before)

            @testset "1:1 target units" begin
                o = DataFrame(year = [2020, 2021], t = [2., 3.]u"d")
                e = DataFrame(year = [2021, 2020], t = [72., 48.]u"hr")
                p = visualize(o, e, :t; index = :year, backend)
                @test (p.opt[:xunit], p.opt[:yunit]) == (u"d", u"d")
                @test points(p) == points(p, 2) == [(2, 2), (3, 3)]
                @test plotbounds(p) == ((2, 3), (2, 3))

                bare = DataFrame(year = o.year, t = [48., 72.])
                p = visualize(bare, e, :t; index = :year, backend)
                @test (p.opt[:xunit], p.opt[:yunit]) == (u"hr", u"hr")
                @test points(p) == [(48, 48), (72, 72)]

                p = visualize(o, e, :t; index = :year, yunit = u"hr", backend)
                @test (p.opt[:xunit], p.opt[:yunit]) == (u"hr", u"hr")
                @test plotbounds(p) == ((48, 72), (48, 72))
                visualize!(p, o, e, :t; index = :year)
                @test points(p, 3) == points(p, 4) == [(48, 48), (72, 72)]

                p = visualize(o, e, :t; index = :year, xunit = u"d", yunit = u"hr",
                    lim = (24u"hr", 4u"d"), backend)
                @test points(p) == [(2, 48), (3, 72)]
                @test points(p, 2) == [(1, 24), (4, 96)]
                @test plotbounds(p) == ((1, 4), (24, 96))
                e.t = [96, 24]u"hr"
                p = visualize(o, e, :t; index = :year, xunit = u"d", backend)
                @test points(p) == [(2, 1), (3, 4)]
                @test plotbounds(p) == ((1, 4), (1, 4))
                e.t = [72, 48]u"g"
                @test_throws Cropbox.Unitful.DimensionError visualize(o, e, :t; index = :year, backend)
            end

            @testset "grouped estimates" begin
                o = DataFrame(year = [2021, 2020, 2020], doy = [22., 20., 20.]u"d", flower = [44., 40., 40.]u"d")
                e = DataFrame(year = [2020, 2021, 2021, 2020], model = ["A", "B", "A", "B"],
                    doy = [21., 27., 23., 25.]u"d", flower = [42., 54., 46., 50.]u"d")
                original = copy(o), copy(e)
                p = visualize(o, e, :doy; index = :year, group = :model, backend,
                    names = ["early", "late"], colors = [:red, :blue])
                @test points(p) == [(20, 21), (20, 21), (22, 23)]
                @test points(p, 2) == [(20, 25), (20, 25), (22, 27)]
                @test p.opt[:names] == ["early", "late", ""]
                @test p.opt[:colors][1:2] == [:red, :blue]
                @test p.opt[:legend] == "model"
                @test p.opt[:kinds] == [:scatter, :scatter, :line]
                @test plotbounds(p) == ((20, 27), (20, 27))
                backend == :Makie && show(IOBuffer(), MIME"image/png"(), p)

                q = visualize(o, e, [:doy, :flower]; index = :year, group = :model, backend)
                @test q.opt[:names] == ["A: doy", "A: flower", "B: doy", "B: flower", ""]
                @test points(q, 2) == [(40, 42), (40, 42), (44, 46)]
                @test points(q, 3) == points(p, 2)
                @test visualize(o, e, :doy; index = :year, backend).opt[:names][1] == ""

                os, es = copy(o), copy(e)
                os.dose, es.dose = [1, 1, 2]u"g", [1000, 2000, 1000, 2000]u"mg"
                q = visualize(view(os, :, :), view(es, :, :), :doy; index = :year, group = [:dose, :model], backend)
                @test points(q) == [(20, 21), (22, 23)]
                @test points(q, 2) == [(20, 25)]
                @test q.opt[:legend] == "dose (mg), model"

                unreached = copy(e)
                unreached.doy[unreached.model .== "A"] .= NaN*u"d"
                q = visualize(o, unreached, :doy; index = :year, group = :model, backend)
                @test all(isnan, q.opt[:Ys][1])
                @test points(q, 2) == points(p, 2)
                for options in ((; names = ["short"]), (; colors = [:red]))
                    @test_throws ArgumentError visualize(o, e, :doy; index = :year, group = :model, backend, options...)
                end
                @test_throws ArgumentError visualize(o, e[1:0, :], :doy; index = :year, group = :model, backend)
                @test visualize!(p, o, e, :doy; index = :year, group = :model, lim = (20, 27)) === p
                @test plotbounds(p) == ((20, 27), (20, 27))
                @test isequal((o, e), original)
            end
        end
    end

    @testset "UnicodePlots heatmap grids" begin
        df = DataFrame(x = [2, 1, 2], y = [2, 1, 1], z = [missing, 2., 4.])
        @test isequal(last(Cropbox.makegrid(df.x, df.y, df.z)), [2 NaN; 4 NaN])
        @test_throws ArgumentError visualize(vcat(df, df), :x, :y, :z; backend = :UnicodePlots)
        for d in (df, df[2:2, :])
            p = visualize(d, :x, :y, :z; backend = :UnicodePlots, aspect = 2)
            @test size(p[].graphics.grid) == (length(unique(d.y)), length(unique(d.x)))
            @test !isempty(repr(MIME"text/plain"(), p[]))
            @test all(isfinite, p[].cmap.lim)
        end
        irregular = DataFrame(x = [0, 1, 3], y = [0, 0, 0], z = [1, 2, 3])
        @test_throws ArgumentError visualize(irregular, :x, :y, :z; backend = :UnicodePlots)
    end

    @testset "UnicodePlots contours" begin
        df = DataFrame(x = repeat([0, 1, 3], inner = 2), y = repeat([0, 2], 3), z = 0:5)
        p = @test_logs visualize(df, :x, :y, :z; backend = :UnicodePlots, kind = :contour, zlim = (0, 10), legend = false)
        @test p[].graphics isa Cropbox.UnicodePlots.BrailleCanvas
        @test p[].cmap.lim == (0, 10)
        @test !p[].cmap.bar
        @test !isempty(repr(MIME"text/plain"(), p[]))
        @test_logs (:warn, r"unsupported contour interval") visualize(df, :x, :y, :z; backend = :UnicodePlots, kind = :contour, zgap = 2)
        @test_throws ArgumentError visualize(df[1:2, :], :x, :y, :z; backend = :UnicodePlots, kind = :contour)
    end

    @testset "heatmap limits and colorbar" begin
        df = DataFrame(x=[1, 1, 2, 2], y=[1, 2, 1, 2], z=[2., 3., 4., 5.])
        for backend in (:Makie, :UnicodePlots)
            p = visualize(view(df, [4, 1, 3, 2], :), :x, :y, :z; backend)
            @test p.opt[:Z] == df.z[[4, 1, 3, 2]]
            @test p.opt[:zlim] == (2, 5)
            units = DataFrame(x = df.x*u"hr", y = df.y*u"m", z = df.z*u"g")
            q = visualize(view(units, :, :), :x, :y, :z; backend)
            @test (q.opt[:xunit], q.opt[:yunit], q.opt[:zunit]) == (u"hr", u"m", u"g")
        end
        @test_throws ArgumentError visualize(df, :x, :y, :z; backend = :Gadfly)
        for legend in (true, false)
            p = @test_logs visualize(df, :x, :y, :z; backend=:UnicodePlots, zlim=(0, 10), legend)
            @test p[].cmap.lim == (0, 10)
            @test p[].cmap.bar == legend
        end
        output(df) = repr(MIME"text/plain"(), visualize(df, :x, :y, :z; backend = :UnicodePlots)[]; context = :color => true)
        @test output(df) == output(df[[4, 1, 3, 2], :])
    end

    include("visualize/flow.jl")
end
