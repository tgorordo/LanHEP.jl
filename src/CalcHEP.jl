"""
    CalcHEP

A Julia representation of the CalcHEP model files LanHEP emits (`-ca` output):
the particle table, independent variables, dependent constraints, and the
Lagrangian (interaction vertices). Read a `run_lanhep` output directory into a
[`CalcHEPModel`](@ref) with [`read_calchep_model`](@ref).

The four files (for model number `N`) are `prtcls<N>.mdl`, `vars<N>.mdl`,
`func<N>.mdl`, `lgrng<N>.mdl`. Each is a title line, a section keyword, a
`|`-delimited column header, then `|`-delimited data rows.

Expressions (constraint formulas, vertex factors and Lorentz structures) are kept
as strings — CalcHEP's are `^`-power algebra, so a constraint like `sqrt(1-SW^2)`
is one `FORM.parse_form_expr` call away from a TermInterface tree if you want to
manipulate it.
"""
module CalcHEP

export CalcHEPModel, CalcHEPParticle, CalcHEPVariable, CalcHEPConstraint,
       CalcHEPVertex, read_calchep_model

# ===========================================================================
# Records
# ===========================================================================
"""
    CalcHEPParticle

One row of the particle table: names, PDG code, `2*spin`, mass/width parameter
names, color rep (1/3/8), auxiliary flags, and LaTeX names.
"""
struct CalcHEPParticle
    fullname::String
    name::String            # P
    antiname::String        # aP
    pdg::Int                # number (0 if undeclared)
    spin2::Int              # 2 * spin
    mass::String            # parameter name, or "0"
    width::String
    color::Int              # 1, 3, 8
    aux::String             # gauge/aux flags (e.g. "G", "L"), or ""
    latex::String
    latex_anti::String
end

"""
    CalcHEPVariable

An independent (numeric) model parameter: `name = value  % comment`.
"""
struct CalcHEPVariable
    name::String
    value::Float64
    comment::String
end

"""
    CalcHEPConstraint

A dependent parameter defined by an `expression` (with an optional `%` comment).
"""
struct CalcHEPConstraint
    name::String
    expression::String
    comment::String
end

"""
    CalcHEPVertex

An interaction vertex: the (3 or 4) `particles`, a scalar `factor`, and the
Lorentz-structure `expression` (CalcHEP notation: `m1.m2` dot products, `G(m3)`
gammas, `^` powers, …).
"""
struct CalcHEPVertex
    particles::Vector{String}
    factor::String
    expression::String
end

"""
    CalcHEPModel

A full CalcHEP model: `title`, model `number`, and the four record tables.
"""
struct CalcHEPModel
    title::String
    number::Int
    particles::Vector{CalcHEPParticle}
    variables::Vector{CalcHEPVariable}
    constraints::Vector{CalcHEPConstraint}
    vertices::Vector{CalcHEPVertex}
end

function Base.show(io::IO, m::CalcHEPModel)
    print(io, "CalcHEPModel(\"", m.title, "\", #", m.number, "; ",
          length(m.particles), " particles, ", length(m.variables), " variables, ",
          length(m.constraints), " constraints, ", length(m.vertices), " vertices)")
end

# ===========================================================================
# Low-level table reader
# ===========================================================================
# Split a CalcHEP data row on '|' into trimmed String fields.
_split_fields(line) = String.(strip.(split(line, '|')))

# Read one CalcHEP file: title (line 1), section keyword (line 2), then the
# '|'-delimited data rows (line 3 is the column header and is skipped).
function _read_table(path::AbstractString)
    isfile(path) || error("CalcHEP: file not found: $path")
    lines = readlines(path)
    length(lines) >= 3 || error("CalcHEP: $path is too short to be a model file")
    title = String(strip(lines[1]))
    section = String(strip(lines[2]))
    rows = [_split_fields(l) for l in @view(lines[4:end]) if !isempty(strip(l))]
    return (; title, section, rows)
end

# '<expr> % <comment>' -> ("<expr>", "<comment>")
function _split_comment(s::AbstractString)
    parts = split(s, '%'; limit = 2)
    return (String(strip(parts[1])), length(parts) > 1 ? String(strip(parts[2])) : "")
end

_field(f, i) = i <= length(f) ? f[i] : ""

# (not `something(tryparse(…), error(…))`: arguments are eager, so that always throws)
function _int(s, what)
    v = tryparse(Int, s)
    v === nothing && error("CalcHEP: expected an integer for $what, got '$s'")
    return v
end
function _float(s, what)
    v = tryparse(Float64, s)
    v === nothing && error("CalcHEP: expected a number for $what, got '$s'")
    return v
end

# ===========================================================================
# Per-section parsers
# ===========================================================================
function _parse_particles(rows)
    ps = CalcHEPParticle[]
    for f in rows
        length(f) >= 11 || error("CalcHEP particles: malformed row: " * join(f, '|'))
        push!(ps, CalcHEPParticle(
            f[1], f[2], f[3],
            isempty(f[4]) ? 0 : _int(f[4], "PDG number of $(f[2])"),   # 0 = undeclared
            _int(f[5], "spin2 of $(f[2])"),
            f[6], f[7],
            _int(f[8], "color of $(f[2])"),
            f[9], f[10], f[11]))
    end
    return ps
end

function _parse_variables(rows)
    vs = CalcHEPVariable[]
    for f in rows
        length(f) >= 2 || error("CalcHEP variables: malformed row: " * join(f, '|'))
        push!(vs, CalcHEPVariable(f[1], _float(f[2], "value of $(f[1])"), _field(f, 3)))
    end
    return vs
end

function _parse_constraints(rows)
    cs = CalcHEPConstraint[]
    for f in rows
        length(f) >= 2 || error("CalcHEP constraints: malformed row: " * join(f, '|'))
        expr, comment = _split_comment(f[2])
        push!(cs, CalcHEPConstraint(f[1], expr, comment))
    end
    return cs
end

function _parse_lagrangian(rows)
    vs = CalcHEPVertex[]
    for f in rows
        length(f) >= 6 || error("CalcHEP lagrangian: malformed row: " * join(f, '|'))
        particles = filter(!isempty, f[1:4])          # 3- or 4-point
        push!(vs, CalcHEPVertex(particles, f[5], f[6]))
    end
    return vs
end

# ===========================================================================
# Top-level reader
# ===========================================================================
function _infer_number(dir)
    for f in readdir(dir)
        m = match(r"^prtcls(\d+)\.mdl$", f)
        m === nothing || return parse(Int, m.captures[1])
    end
    error("CalcHEP: no prtcls<N>.mdl found in $dir")
end

"""
    read_calchep_model(dir; number=nothing) -> CalcHEPModel

Read the four CalcHEP model files from `dir` (a `run_lanhep(...; format=:calchep)`
output directory) into a [`CalcHEPModel`](@ref). The model `number` is inferred
from the `prtcls<N>.mdl` filename unless given explicitly.

```julia
out   = run_lanhep(m; format=:calchep)
model = read_calchep_model(out)
model.particles          # Vector{CalcHEPParticle}
model.vertices           # Vector{CalcHEPVertex}
```
"""
function read_calchep_model(dir::AbstractString; number::Union{Integer,Nothing}=nothing)
    n = number === nothing ? _infer_number(dir) : Int(number)
    prt = _read_table(joinpath(dir, "prtcls$n.mdl"))
    var = _read_table(joinpath(dir, "vars$n.mdl"))
    fun = _read_table(joinpath(dir, "func$n.mdl"))
    lag = _read_table(joinpath(dir, "lgrng$n.mdl"))
    return CalcHEPModel(prt.title, n,
        _parse_particles(prt.rows),
        _parse_variables(var.rows),
        _parse_constraints(fun.rows),
        _parse_lagrangian(lag.rows))
end

end # module
