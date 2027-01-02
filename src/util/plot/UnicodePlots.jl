import UnicodePlots

detectbackend(::Plot{<:UnicodePlots.Plot}) = :UnicodePlots

struct TerminalPanels{P}
    plots::P
    title::String
end
detectbackend(::Plot{<:TerminalPanels}) = :UnicodePlots
panelgrid(draw, ::Val{:UnicodePlots}, ys, title) = begin
    ps = [draw(j, true) for j in eachindex(ys)]
    Plot(TerminalPanels(ps, string(something(title, ""))); panels = ps)
end

Base.show(io::IO, ::MIME"text/plain", g::TerminalPanels) = show(io, g)
Base.show(io::IO, m::MIME"text/plain", p::Plot{<:TerminalPanels}) = show(io, m, p[])
Base.show(io::IO, g::TerminalPanels) = begin
    o = first(g.plots).opt
    width = displaysize(io)[2]
    isempty(g.title) || println(io, g.title)
    cells = [split(chomp(sprint(show, p[]; context = io)), '\n') for p in g.plots]
    columns(s) = textwidth(Base.ANSIIterator(s))
    w = maximum(lines -> maximum(columns, lines), cells)
    nc = clamp((width + 2) ÷ (w + 2), 1, panelcols(length(cells)))
    for row in Iterators.partition(cells, nc), i in 1:maximum(length, row)
        for (j, lines) in enumerate(row)
            s = get(lines, i, "")
            print(io, s)
            j < length(row) && print(io, " " ^ (w + 2 - columns(s)))
        end
        println(io)
    end
    axes = join(("$k: $(strip(v))" for (k, v) in (("x", o[:xlab]), ("y", o[:ylab])) if !isempty(v)), "   ")
    print(io, axes)
    if any(!isempty, o[:names])
        isempty(axes) || println(io)
        print(io, o[:legend])
        col = textwidth(o[:legend])
        for (name, color) in zip(o[:names], o[:colors])
            isempty(name) && continue
            n = textwidth(name) + 2
            if col > 0 && col + n + 2 > width
                println(io)
                col = 0
            end
            col > 0 && print(io, "  ")
            UnicodePlots.print_color(io, color, "━ ", name)
            col += (col > 0 ? 2 : 0) + n
        end
    end
end

plotvalue(v::Dates.TimeType) = Dates.value(v)
plotvalue(v) = v

plot2!(::Val{:UnicodePlots}, p::Union{Plot,Nothing}, X, Ys; kind, linestyle, title, xlab, ylab, legend, legendpos, names, colors, xlim, ylim, ycat, xunit, yunit, aspect, _panel, width = isnothing(_panel) ? 40 : 25, height = isnothing(_panel) ? 15 : 10) = begin
    isnothing(xlim) && (xlim = findlim(X))
    isnothing(ylim) && (ylim = findlim(vcat(Ys...)))
    canvas = if get(ENV, "CI", nothing) == "true"
        UnicodePlots.DotCanvas
    else
        UnicodePlots.BrailleCanvas
    end

    if kind == :line || kind == :scatterline
        plot! = UnicodePlots.lineplot!
    elseif kind == :scatter
        plot! = UnicodePlots.scatterplot!
    elseif kind == :step
        plot! = UnicodePlots.stairs!
        if !isnothing(ycat)
            ycat = something(getplotopt(p, :ycat), ycat)
            all(in(ycat), Iterators.flatten(Ys)) || throw(ArgumentError("set ycat in the initial terminal plot to include every category"))
            #HACK: convert symbol array to integer index array
            ylim = (1, length(ycat))
            Ys = indexin.(Ys, Ref(ycat))
            height = length(ycat)
        end
    elseif kind == :hline
        plot! = UnicodePlots.hline!
        #HACK: no clipping on x axis
        Ys = [nothing]
    elseif kind == :vline
        plot! = UnicodePlots.vline!
        #HACK: no clipping on y axis
        Ys = [nothing]
    else
        error("unrecognized plot kind = $kind")
    end

    !isnothing(legendpos) && @warn "unsupported legend position = $legendpos"
    all(==(:solid), linestyle isa AbstractVector ? linestyle : (linestyle,)) || @warn "UnicodePlots renders line style $linestyle as a solid line"

    create_colors(colors; n0=0) = begin
        n = length(colors)
        C = collect(Iterators.take(Iterators.cycle(UnicodePlots.COLOR_CYCLE[]), n+n0))[n0+begin:end]
        f(c::Int, _) = p.opt[:colors][c]
        f(c, _) = c
        f(::Nothing, i) = C[i]
        [f(c, i) for (i, c) in enumerate(colors)]
    end

    #HACK: handle x-axis type of Date/DateTime adapted from UnicodePlots.lineplot()
    xlimval = plotvalue.(xlim)
    x = plotvalue.(X)

    annotate_x_axis!(obj) = begin
        #HACK: override xlim string (for Date/DateTime)
        UnicodePlots.label!(obj, :bl, string(xlim[1]), color=:dark_gray)
        UnicodePlots.label!(obj, :br, string(xlim[2]), color=:dark_gray)
    end

    annotate_y_axis!(obj) = begin
        if kind == :step && !isnothing(ycat)
            #HACK: show original string of symbol instead of index number
            for (i, y) in zip(height:-1:1, ycat)
                UnicodePlots.label!(obj, :l, i, string(y), color=:dark_gray)
            end
        end
    end

    if isnothing(p)
        a = Float64[]
        !isnothing(aspect) && (width = round(Int, aspect * 2height))
        obj = UnicodePlots.Plot(a, a; canvas, title, xlabel = isnothing(_panel) ? xlab : "", ylabel = isnothing(_panel) ? ylab : "", xlim = xlimval, ylim, width, height)
        isnothing(_panel) && UnicodePlots.label!(obj, :r, legend)
        annotate_x_axis!(obj)
        annotate_y_axis!(obj)
        p = Plot(obj; Xs=[], Ys=[], kinds=[], colors=[], names=[], title, xlab, ylab, legend, legendpos, xlim, ylim, ycat, xunit, yunit, aspect, width, height)
    end
    colors = create_colors(colors; n0=length(p.opt[:Ys]))
    for (i, (Y, name)) in enumerate(zip(Ys, names))
        #HACK: UnicodePlots can't handle missing
        Y = coalesce.(Y, NaN)
        color = colors[i]
        plot!(p.obj, x, Y; name = isnothing(_panel) ? name : "", color)
        kind == :scatterline && UnicodePlots.scatterplot!(p.obj, x, Y; color, marker = :circle)
        #TODO: remember colors
        update!(p; Xs=[X], Ys=[Y], kinds=[kind], colors=[color], names=[name])
    end
    p
end

plot3!(::Val{:UnicodePlots}, X, Y, Z; kind, title, legend, legendpos, xlab, ylab, zlab, xlim, ylim, zlim, xunit, yunit, zunit, zgap, zlabgap, aspect, width=nothing, height=30) = begin
    kind in (:heatmap, :contour) || throw(ArgumentError("unrecognized plot kind = $kind"))

    !isnothing(legendpos) && @warn "unsupported legend position = $legendpos"

    !isnothing(zgap) && @warn "unsupported contour interval = $zgap"
    !isnothing(zlabgap) && @warn "unsupported countour label interval = $zlabgap"

    x, y, M = makegrid(X, Y, Z)
    M = permutedims(M)

    kind == :heatmap && (height = min(height, length(y)))
    !isnothing(aspect) && (width = round(Int, aspect * height))
    kind == :heatmap && !isnothing(width) && (width = min(width, length(x)))
    options = (; title, xlabel = xlab, ylabel = ylab, zlabel = zlab, xlim, ylim, zlim, colorbar = legend, width, height)
    obj = if kind == :heatmap
        fact(a) = length(a) == 1 ? 1 : (last(a) - first(a)) / (length(a) - 1)
        xfact, yfact = fact(x), fact(y)
        all(d -> isapprox(d, xfact), diff(x)) && all(d -> isapprox(d, yfact), diff(y)) ||
            throw(ArgumentError("terminal heatmaps require evenly spaced coordinates"))
        UnicodePlots.heatmap(M; options..., xfact, yfact, xoffset = first(x), yoffset = first(y))
    else
        length(x) > 1 && length(y) > 1 || throw(ArgumentError("contours require at least two coordinates on each axis"))
        UnicodePlots.contourplot(x, y, M; options...)
    end
    Plot(obj; X, Y, Z, kind, title, legend, legendpos, xlab, ylab, zlab, xlim, ylim, zlim, xunit, yunit, zunit, aspect, width, height)
end
