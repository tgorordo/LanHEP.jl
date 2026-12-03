using LanHEP
using TermInterface
using Test

const LANHEP_AVAILABLE = try
    isfile(LanHEP.build!())
catch err
    @warn "LanHEP unavailable (artifact not bound / build failed); skipping integration tests" exception = err
    false
end

@testset "LanHEP.jl" begin

    @testset "expression building" begin
        @lsymbols a b A deriv
        @lfunctions f
        @test a == LSym(:a)
        @test a isa LExpr
        @test (a + b) == LCall(+, LExpr[a, b])
        @test (a * b) == LCall(*, LExpr[a, b])
        @test (a - b) == LCall(-, LExpr[a, b])
        @test (-a) == LCall(-, LExpr[a])
        @test (a^2) == LCall(^, LExpr[a, LNum(2)])
        @test A[:mu] == LCall(:index, LExpr[A, LSym(:mu)])
        @test A[:mu, :nu] == LCall(:index, LExpr[A, LSym(:mu), LSym(:nu)])
        @test f(a, b) == LCall(:f, LExpr[a, b])
        @test sqrt(a) == LCall(:sqrt, LExpr[a])
        @test LNum(2) == LNum(2 // 1)
    end

    @testset "parser" begin
        @lsymbols a b c A G SW
        @lfunctions f
        @test parse_lanhep_expr("a") == a
        @test parse_lanhep_expr("2") == LNum(2)
        @test parse_lanhep_expr("0.3133") == LNum(0.3133)
        @test parse_lanhep_expr("a+b") == a + b
        @test parse_lanhep_expr("a-b") == a - b
        @test parse_lanhep_expr("-a") == -a
        @test parse_lanhep_expr("a*b*c") == a * b * c
        @test parse_lanhep_expr("a**2") == a^2
        @test parse_lanhep_expr("a*b**2") == a * b^2
        @test parse_lanhep_expr("A^mu") == A[:mu]
        @test parse_lanhep_expr("A^mu^nu") == A[:mu, :nu]
        @test parse_lanhep_expr("(a+b)*c") == (a + b) * c
        @test parse_lanhep_expr("f(a,b)") == f(a, b)
        @test parse_lanhep_expr("sqrt(1-SW**2)") == sqrt(1 - SW^2)
        @test parse_lanhep_expr("'W+'") == LSym(Symbol("W+"))

        @test_throws ErrorException parse_lanhep_expr("")
        @test_throws ErrorException parse_lanhep_expr("a+")
        @test_throws ErrorException parse_lanhep_expr("(a+b")
        @test_throws ErrorException parse_lanhep_expr("'W+")
    end

    @testset "serializer (to_lanhep)" begin
        @lsymbols a b c d A deriv SW
        @test to_lanhep(a) == "a"
        @test to_lanhep(LNum(0.3133)) == "0.3133"
        @test to_lanhep(a + b) == "a+b"
        @test to_lanhep(a - b) == "a-b"
        @test to_lanhep(a * b) == "a*b"
        @test to_lanhep(-a) == "-a"
        @test to_lanhep(a^2) == "a**2"
        @test to_lanhep(A[:mu]) == "A^mu"
        @test to_lanhep(A[:mu, :nu]) == "A^mu^nu"
        @test to_lanhep((a + b) * (c + d)) == "(a+b)*(c+d)"
        @test to_lanhep(a^(b + c)) == "a**(b+c)"
        @test to_lanhep((a + b)^2) == "(a+b)**2"
        @test to_lanhep(a / b) == "a/b"
        @test to_lanhep(sqrt(1 - SW^2)) == "sqrt(1-SW**2)"
        @test to_lanhep(deriv[:mu]*A[:nu] - deriv[:nu]*A[:mu]) ==
              "deriv^mu*A^nu-deriv^nu*A^mu"
        @test to_lanhep(LCall(+, LExpr[a, (-3) * b])) == "a-3*b"
    end

    @testset "round-trips (parse of to_lanhep)" begin
        for s in ["a+b", "a*b*c", "a**2", "A^mu", "A^mu^nu",
                  "deriv^mu*A^nu-deriv^nu*A^mu", "sqrt(1-SW**2)",
                  "a*b**2-c/2", "f(a,b)+g^mu", "0.5*a+3", "-a*b+c",
                  "i*gg*f_SU3^a^b^c*G^mu^b*G^nu^c"]
            e = parse_lanhep_expr(s)
            @test parse_lanhep_expr(to_lanhep(e)) == e
        end
    end

    @testset "TermInterface" begin
        @lsymbols a b A
        e = a * b + a
        @test isexpr(e)
        @test iscall(e)
        @test operation(e) === (+)
        @test arguments(e) == LExpr[a * b, a]
        @test head(e) === operation(e)
        @test children(e) == arguments(e)
        @test !iscall(a)
        @test !isexpr(LNum(3))
        @test maketerm(typeof(e), operation(e), arguments(e), nothing) == e
        @test operation(a^2) === (^)
        @test operation(A[:mu]) === :index
    end

    @testset "macros" begin
        @lsymbols p q A
        @lfunctions ghost
        @test p == LSym(:p)
        @test ghost(p) == LCall(:ghost, LExpr[p])
        @test lex"a+b" == LSym(:a) + LSym(:b)
        @test lex"A^mu" == A[:mu]
        @test lex"a**2" == LSym(:a)^2
        @test lanhep"lterm a*b.\n% $x \n" == "lterm a*b.\\n% \$x \\n"   # raw: no interpolation/escapes
    end

    @testset "model serialization" begin
        @lsymbols ee A e1 E1 gamma deriv

        @test LanHEP._mdl(lparameter(:ee, 0.3133; description="Electric charge")) ==
              "parameter ee = 0.3133: 'Electric charge'"
        @test LanHEP._mdl(lvector(:A; antiname=:A, fullname="photon")) ==
              "vector A/A: photon"
        @test LanHEP._mdl(lspinor(:e1; fullname="electron", mass=(:me, 0.000511))) ==
              "spinor e1: (electron, mass me = 0.000511)"
        @test LanHEP._mdl(lvector(:G; antiname=:G, fullname="gluon",
                                  color=:c8, gauge=true)) ==
              "vector G/G: (gluon, color c8, gauge)"
        @test LanHEP._mdl(lspinor(:q; fullname="quark", color=:c3, mass=(:Mq, 0.02))) ==
              "spinor q: (quark, color c3, mass Mq = 0.02)"
        @test LanHEP._mdl(llet(:F, deriv[:mu]*A[:nu] - deriv[:nu]*A[:mu];
                               indices=[:mu, :nu])) ==
              "let F^mu^nu = deriv^mu*A^nu-deriv^nu*A^mu"
        @test LanHEP._mdl(lterm(ee * E1 * gamma * A * e1)) ==
              "lterm ee*E1*gamma*A*e1"
        @test LanHEP._mdl("option ReduceGamma5=0.") == "option ReduceGamma5=0."

        m = LModel("qed", 1)
        push_statement!(m, lparameter(:ee, 0.3133; description="Electric charge"))
        push_statement!(m, lvector(:A; antiname=:A, fullname="photon"))
        push_statement!(m, lspinor(:e1; fullname="electron", mass=(:me, 0.000511)))
        push_statement!(m, lterm(ee * E1 * gamma * A * e1))
        mdl = to_mdl(m)
        @test occursin("model qed/1.", mdl)
        @test occursin("parameter ee = 0.3133: 'Electric charge'.", mdl)
        @test occursin("vector A/A: photon.", mdl)
        @test occursin("spinor e1: (electron, mass me = 0.000511).", mdl)
        @test occursin("lterm ee*E1*gamma*A*e1.", mdl)
        @test endswith(strip(mdl), ".")

        m2 = LModel("x", 3)
        push_statement!(m2, "option ReduceGamma5=0.")
        push_statement!(m2, "keys gauge_fixing=Feynman")
        mdl2 = to_mdl(m2)
        @test occursin("option ReduceGamma5=0.", mdl2)
        @test !occursin("0..", mdl2)
        @test occursin("keys gauge_fixing=Feynman.", mdl2)
    end

    @testset "internals" begin
        @test LanHEP._lanhep_format_flags(:calchep)    == ["-ca"]
        @test LanHEP._lanhep_format_flags(:ufo)        == ["-ufo"]
        @test LanHEP._lanhep_format_flags(:micromegas) == ["-mOmega"]
        @test LanHEP._lanhep_format_flags(:default)    == String[]
        @test_throws ErrorException LanHEP._lanhep_format_flags(:bogus)
        @test LanHEP._safename("qed") == "qed"
        @test LanHEP._safename("Stand. Model") == "Stand__Model"
    end

    if LANHEP_AVAILABLE
        @testset "LanHEP integration (build + run QED)" begin
            @lsymbols ee A e1 E1 gamma
            m = LModel("qedrun", 1)
            push_statement!(m, lparameter(:ee, 0.3133; description="Electric charge"))
            push_statement!(m, lvector(:A; antiname=:A, fullname="photon"))
            push_statement!(m, lspinor(:e1; fullname="electron", mass=(:me, 0.000511)))
            push_statement!(m, lterm(ee * E1 * gamma * A * e1))

            out = run_lanhep(m; format=:calchep)
            @test isdir(out)
            files = readdir(out)
            @test any(f -> startswith(f, "prtcls") && endswith(f, ".mdl"), files)
            lgrng = filter(f -> startswith(f, "lgrng") && endswith(f, ".mdl"), files)
            @test !isempty(lgrng)
            @test filesize(joinpath(out, first(lgrng))) > 0

            cm = lhp(m)
            @test cm isa CalcHEPModel
            @test any(p -> p.name == "e1", cm.particles)
            @test any(v -> v.name == "ee", cm.variables)
        end
    else
        @testset "LanHEP integration (skipped)" begin
            @test_skip run_lanhep(LModel("x", 1))
        end
    end
end
