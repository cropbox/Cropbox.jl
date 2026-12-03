import Makie
import CairoMakie
using Dates: Date, DateTime, Time, year, month, day

classic_ticklabels(values) = Makie.get_ticklabels(Makie.automatic, values)
classic_ticklabels(values::AbstractVector{<:Union{Date,DateTime}}) = begin
    labels = String[]
    for (i, t) in enumerate(values)
        prev = i == 1 ? nothing : values[i - 1]
        format = isnothing(prev) || year(t) != year(prev) ? "u d, yyyy" :
            Date(t) == Date(prev) ? "HH:MM:SS" :
            month(t) != month(prev) ? (day(t) == 1 ? "u" : "u d") : "d"
        if t isa DateTime && Time(t) != Time(0) && format != "HH:MM:SS"
            format *= "\nHH:MM:SS"
        end
        push!(labels, Dates.format(t, format))
    end
    labels
end

# Gadfly's categorical palette, expressed using Colors through Makie.
const CLASSIC_COLORS = Makie.distinguishable_colors(32, [Makie.LCHab(70, 60, 240)];
    transform = c -> Makie.deuteranopic(c, 0.5),
    lchoices = [65, 70, 75, 80], cchoices = [0, 50, 60, 70], hchoices = range(0, 330; length = 24))
const CLASSIC_COLORMAP = [Makie.LCHab(min(80, 100 - 70abs(2r - 1)^1.5), max(10, 40abs(2r - 1)), (1-r)*260 + r*10)
    for r in range(0, 1; length = 256)]

theme_classic() = begin
    # Makie 0.24 only searches its fallback list, not system fonts, for missing glyphs.
    lock(Makie.FONT_LOCK) do
        font = Makie.to_font(joinpath(pkgdir(@__MODULE__), "assets", "fonts", "NotoSansCJKkr-Regular.otf"))
        fallbacks = Makie.alternativefonts()
        font in fallbacks || push!(fallbacks, font)
    end
    major, minor = "#564A55", "#6C606B"
    fonts = (; regular = Makie.assetpath("fonts", "NotoSans-Regular.ttf"), bold = Makie.assetpath("fonts", "NotoSans-Bold.ttf"))
    Makie.Theme(;
        size = (560, 350), figure_padding = (14, 32, 7, 14), colgap = 10,
        fontsize = 12, fonts, textcolor = major,
        palette = (; color = CLASSIC_COLORS), colormap = CLASSIC_COLORMAP,
        linewidth = 0.85, markersize = 4,
        Scatter = (; strokewidth = 0), ScatterLines = (; strokewidth = 0),
        Axis = (;
            backgroundcolor = :white,
            titlefont = :regular, titlesize = 12, titlecolor = major, titlegap = 12,
            xlabelsize = 12, ylabelsize = 12,
            xlabelcolor = major, ylabelcolor = major,
            xlabelpadding = 12, ylabelpadding = 12,
            xtickformat = classic_ticklabels, ytickformat = classic_ticklabels,
            xticklabelsize = 10, yticklabelsize = 10,
            xticklabelcolor = minor, yticklabelcolor = minor,
            xticklabelpad = 5, yticklabelpad = 5,
            xticksvisible = false, yticksvisible = false,
            xgridcolor = "#D0D0E0", ygridcolor = "#D0D0E0",
            xgridwidth = 0.57, ygridwidth = 0.57,
            xgridstyle = Makie.Linestyle([0, 2.5, 5]), ygridstyle = Makie.Linestyle([0, 2.5, 5]),
            topspinevisible = false, rightspinevisible = false, leftspinevisible = false, bottomspinevisible = false),
        Legend = (;
            framevisible = false,
            padding = (0, 0, 0, 0),
            titlefont = :regular, titlesize = 11, titlecolor = "#362A35",
            titlehalign = :left, titlegap = 4,
            labelsize = 9.5, labelcolor = "#4C404B",
            patchsize = (10, 7), rowgap = 1),
        Colorbar = (;
            width = 7, height = 90, tellheight = false,
            labelsize = 11, labelcolor = major,
            ticklabelsize = 10, ticklabelcolor = minor,
            ticksvisible = false, spinewidth = 0,
            topspinevisible = false, rightspinevisible = false, leftspinevisible = false, bottomspinevisible = false))
end

detectbackend(::Plot{<:Makie.Figure}) = :Makie

writeimage(name::AbstractString, p::Plot{<:Makie.Figure}; format = nothing, kw...) = begin
    name, _ = imagefile(name, format)
    CairoMakie.save(name, p[]; backend = CairoMakie, kw...)
    name
end

figure(X; title, xlab, ylab, aspect) = Makie.with_theme(theme_classic()) do
    f = Makie.Figure()
    f, plotaxis(f[1, 1], X; title, xlab, ylab, aspect)
end

plotaxis(pos, X; title, xlab, ylab, aspect, ticks = 8) = begin
    aspect = isnothing(aspect) ? nothing : Makie.AxisAspect(aspect)
    xticks = Base.nonmissingtype(eltype(X)) <: Real ? Makie.WilkinsonTicks(ticks; k_min = min(4, ticks - 2)) : Makie.automatic
    Makie.Axis(pos; title, xlabel = xlab, ylabel = ylab, aspect, xticks)
end

# Gadfly places a key's left edge and vertical centre relative to the panel.
keybox(ax, pos) = Makie.lift(ax.scene.viewport) do r
    Makie.Rect2f(r.origin .+ (pos[1] * r.widths[1], -pos[2] * r.widths[2]), r.widths)
end

legend!(p, slot = p.obj[1, 2]) = begin
    old = getplotopt(p, :key)
    isnothing(old) || Makie.delete!(old)
    entries = p.opt[:entries]
    isempty(entries) && return
    title = isempty(p.opt[:legend]) ? nothing : p.opt[:legend]
    pos = p.opt[:legendpos]
    p.opt[:key] = if isnothing(pos)
        Makie.Legend(slot, entries, p.opt[:labels], title)
    elseif pos isa Symbol
        Makie.axislegend(p.opt[:axis], entries, p.opt[:labels], title; position = pos)
    else
        Makie.Legend(p.obj, entries, p.opt[:labels], title;
            bbox = keybox(p.opt[:axis], pos), halign = :left, valign = :center, margin = (0, 0, 0, 0),
            tellwidth = false, tellheight = false)
    end
end

panelgrid(draw, ::Val{:Makie}, ys, title) = Makie.with_theme(theme_classic()) do
    nc = panelcols(length(ys))
    nr = cld(length(ys), nc)
    f = Makie.Figure(size = (max(560, 110 + 220nc), 65 + 190nr))
    ps = map(eachindex(ys)) do j
        r, c = fldmod1(j, nc)
        p = draw(j, (f, f[r, c]))
        ax = p.opt[:axis]
        ax.xticklabelsvisible = j + nc > length(ys)
        ax.yticklabelsvisible = c == 1
        p
    end
    Makie.linkaxes!((p.opt[:axis] for p in ps)...)
    o = first(ps).opt
    for i in 1:nc-1
        Makie.colgap!(f.layout, i, first(o[:xlim]) isa Dates.TimeType ? 48 : 28)
    end
    isnothing(title) || Makie.Label(f[0, 1:nc], string(title); tellwidth = false)
    isempty(o[:xlab]) || Makie.Label(f[nr + 1, 1:nc], strip(o[:xlab]); tellwidth = false)
    isempty(o[:ylab]) || Makie.Label(f[1:nr, 0], strip(o[:ylab]); rotation = π / 2, tellheight = false)
    legend!(first(ps), f[1:nr, nc + 1])
    Plot(f; panels = ps)
end

plot2!(::Val{:Makie}, p::Union{Plot,Nothing}, X, Ys;
    kind, linestyle, title, xlab, ylab, legend, legendpos, names, colors, xlim, ylim, ycat, xunit, yunit, aspect, _panel,
) = begin
    kind in (:line, :scatter, :scatterline, :step, :hline, :vline) ||
        throw(ArgumentError("unrecognized plot kind = $kind"))
    if isnothing(p)
        xx = kind == :hline ? xlim : X
        obj, axis = if isnothing(_panel)
            figure(xx; title, xlab, ylab, aspect)
        else
            f, pos = _panel
            f, plotaxis(pos, xx; title, xlab = "", ylab = "", aspect, ticks = 5)
        end
        p = Plot(obj;
            axis, Xs = [], Ys = [], kinds = [], colors = [], names = [], entries = [], labels = [],
            title, xlab, ylab, legend, legendpos,
            xlim, ylim, ycat, xunit, yunit, aspect)
        if !isnothing(ycat)
            axis.ytickformat = Makie.automatic
        end
    end
    ax = p.opt[:axis]
    palette = Makie.theme(ax.scene, :palette)[:color][]
    n0 = length(p.opt[:colors])
    n = kind in (:hline, :vline) ? 1 : length(Ys)
    cats = p.opt[:ycat]
    if !isnothing(cats)
        !isnothing(ycat) && (cats = p.opt[:ycat] = union(cats, ycat))
        ax.yticks = (1:length(cats), string.(cats))
    end
    for i in 1:n
        style = linestyle isa AbstractVector ? linestyle[i] : linestyle
        c = isempty(colors) ? nothing : colors[i]
        color = isnothing(c) ? palette[mod1(n0 + i, length(palette))] :
            c isa Integer ? p.opt[:colors][c] : c
        name = isempty(names) ? "" : names[i]
        Y = kind in (:hline, :vline) ? [] : Ys[i]
        if kind in (:hline, :vline)
            draw! = kind == :hline ? Makie.hlines! : Makie.vlines!
            positions = if eltype(X) <: Union{Date,DateTime}
                dim = kind == :hline ? 2 : 1
                conversion = dim == 1 ? ax.dim1_conversion : ax.dim2_conversion
                isnothing(conversion[]) && (conversion[] = Makie.DateTimeConversion(DateTime))
                Makie.convert_dim_value(ax, dim, X)
            else
                X
            end
            obj = draw!(ax, positions; color, linestyle = style, xautolimits = false, yautolimits = false)
            # the legend draws a line even when its source segments have no join style
            entry = obj => (; joinstyle = :miter)
        else
            y = isnothing(cats) ? coalesce.(Y, NaN) : Int.(indexin(Y, cats))
            order = kind == :scatter ? eachindex(X) : sortperm(X)
            x, y = X[order], y[order]
            entry = if kind == :scatter
                Makie.scatter!(ax, x, y; color)
            elseif kind == :step
                Makie.stairs!(ax, x, y; color, linestyle = style, step = :post)
            elseif kind == :scatterline
                Makie.scatterlines!(ax, x, y; color, linestyle = style)
            else
                Makie.lines!(ax, x, y; color, linestyle = style)
            end
        end
        if !isempty(name)
            push!(p.opt[:entries], entry)
            push!(p.opt[:labels], name)
        end
        update!(p; Xs = [X], Ys = [Y], kinds = [kind], colors = [color], names = [name])
    end
    p.opt[:xlim], p.opt[:ylim] = xlim, ylim
    isnothing(cats) || (ylim = (0.8, length(cats) + 0.2))
    isnothing(xlim) || Makie.xlims!(ax, xlim...)
    isnothing(ylim) || Makie.ylims!(ax, ylim...)
    Makie.reset_limits!(ax)
    isnothing(_panel) && any(!isempty, names) && legend!(p)
    p
end

plot3!(::Val{:Makie}, X, Y, Z;
    kind, title, legend, legendpos, xlab, ylab, zlab, xlim, ylim, zlim, xunit, yunit, zunit, zgap, zlabgap, aspect,
) = begin
    kind in (:heatmap, :contour) || throw(ArgumentError("unrecognized plot kind = $kind"))
    x, y, M = makegrid(X, Y, Z)
    obj, axis = figure(X; title, xlab, ylab, aspect)
    layer = if kind == :heatmap
        Makie.heatmap!(axis, x, y, M; colorrange = zlim)
    else
        levels = isnothing(zgap) ? 100 : collect(zlim[1]:zgap:zlim[2])
        Makie.contour!(axis, x, y, M; levels, colorrange = zlim)
    end
    if kind == :contour && !isnothing(zlabgap)
        # Makie 0.24 can compute a NaN rotation for a single label with an identity tuple.
        tf = Makie.transform_func(axis.scene)
        tf == (identity, identity) && (tf = identity)
        transformation = Makie.Transformation(axis.scene; transform_func = tf)
        Makie.contour!(axis, x, y, M;
            levels = collect(zlim[1]:zlabgap:zlim[2]), colorrange = zlim,
            labels = true, labelcolor = axis.xticklabelcolor[], labelsize = axis.xticklabelsize[],
            linewidth = 0, transformation)
    end
    if legend
        if isnothing(legendpos)
            Makie.Colorbar(obj[1, 2], layer; label = zlab)
        else
            Makie.Colorbar(obj, layer;
                label = zlab,
                bbox = keybox(axis, legendpos), halign = :left, valign = :center,
                tellwidth = false, tellheight = false)
        end
    end
    Makie.xlims!(axis, xlim...)
    Makie.ylims!(axis, ylim...)
    Plot(obj;
        axis, X, Y, Z, kind,
        title, legend, legendpos, xlab, ylab, zlab,
        xlim, ylim, zlim, xunit, yunit, zunit, aspect)
end
