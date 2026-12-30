using Test
using Libxc
using FiniteDifferences

function _fd_derivative(output, point, variable, component)
    x0 = point[variable][component]
    central_fdm(5, 1)(x0) do x
        values = copy(point[variable])
        values[component] = x
        varied_point = merge(point, NamedTuple{(variable,)}((values,)))
        output(varied_point)
    end
end

@testset "Energy / derivative FD consistency" begin
    # A moderate representation of important DFAs
    fd_functionals = (
        :lda_x, :lda_c_pw, :lda_xc_teter93, :lda_c_vwn, :lda_c_pz,
        :gga_x_pbe, :gga_c_pbe, :gga_x_pbe_sol, :gga_c_pbe_sol,
        :hyb_gga_xc_pbeh, :hyb_gga_xc_hse06,
        :mgga_x_tpss, :mgga_x_scan, :mgga_c_scan,
        :mgga_x_r2scan, :mgga_c_r2scan,
        :mgga_x_scanl, :mgga_c_scanl,
        :mgga_x_r2scanl, :mgga_c_r2scanl,
        :mgga_x_b00, :mgga_c_b94, :mgga_x_br89_explicit,
        :mgga_x_lak, :mgga_c_lak,
    )

    # Libxc stores pure second derivatives in Voigt order
    # (1,1), (1,2), ..., (1,n), (2,2), ..., and mixed blocks with A-major indexing.
    function _fd_second_index(a, b, i, j, na, nb)
        a == b || return (i - 1) * nb + j
        i, j = minmax(i, j)
        (i - 1) * na - div(i * (i - 1), 2) + j
    end

    for identifier in fd_functionals, n_spin in 1:2
        @testset "$identifier, n_spin=$n_spin" begin
            func = Functional(identifier; n_spin)
            # A point away from density thresholds and τ = τ_W. Unequal spins and a generic,
            # physical cross-σ component prevent spin-indexing errors from cancelling.
            point = if n_spin == 1
                (rho=[0.2], sigma=[0.15], tau=[0.2], lapl=[0.07])
            else
                (rho=[0.2, 0.13], sigma=[0.1, 0.04, 0.08],
                 tau=[0.18, 0.16], lapl=[0.06, -0.03])
            end
            result = evaluate(func; derivatives=0:2, point...)
            variables = [Symbol(string(potential)[2:end])
                         for potential in Libxc.get_evaluate_arguments(func, 1)]

            for a in variables, i in axes(point[a], 1)
                potential = Symbol(:v, a)
                fd = _fd_derivative(point, a, i) do p
                    sum(p.rho) * only(evaluate(func; derivatives=0:0, p...).zk)
                end
                @test result[potential][i] ≈ fd rtol=1e-4 atol=1e-8

                for b in variables
                    v2name = Symbol("v2", a, a == b ? "2" : b)
                    haskey(result, v2name) || continue
                    potential_b = Symbol(:v, b)
                    for j in axes(result[potential_b], 1)
                        fd2 = _fd_derivative(point, a, i) do p
                            evaluate(func; derivatives=1:1, p...)[potential_b][j]
                        end
                        index = _fd_second_index(a, b, i, j, size(point[a], 1),
                                                 size(result[potential_b], 1))
                        @test result[v2name][index] ≈ fd2 rtol=1e-3 atol=1e-6
                    end
                end
            end
        end
    end
end

@testset "Spin-density clipping and energy / derivative consistency" begin
    point = (rho=[0.02, -0.01], sigma=zeros(3), tau=fill(1e-3, 2), lapl=zeros(2))
    for identifier in (:lda_x, :lda_c_pw, :gga_c_pbe, :mgga_x_r2scan, :mgga_x_r2scanl)
        @testset "$identifier" begin
            func = Functional(identifier; n_spin=2)
            result = evaluate(func; derivatives=0:2, point...)

            # After total-density screening, Libxc 7.2.2 clips each spin channel to its
            # density threshold. Raw and explicitly clipped inputs are equivalent.
            clipped_rho   = max.(point.rho, func.density_threshold)
            clipped_point = merge(point, (rho=clipped_rho,))
            reference     = evaluate(func; derivatives=0:2, clipped_point...)
            test_evaluate_approxeq(result, reference)

            # Let ρ = (ρ_α, ρ_β) be the spin-density vector and let other XC inputs be fixed.
            # E(ρ) = (ρ_α + ρ_β) * ε_xc(ρ) the energy per volume, and C Libxc's
            # spin-channel clipping map. The unclipped input is ρtot = ρα + ρβ.
            # Libxc's vrho is ∇E(C ρ), not the derivative of ρtot * ε_xc(C ρ).
            # This causes the supplied Libxc derivative to be inconsistent with
            # the finite-difference result under clipping.
            # See the discussion in https://github.com/JuliaMolSim/DFTK.jl/pull/1422.
            raw_fd = map(eachindex(point.rho)) do component
                _fd_derivative(point, :rho, component) do p
                    sum(p.rho) * only(evaluate(func; derivatives=0:0, p...).zk)
                end
            end
            @test_broken vec(result.vrho) ≈ raw_fd rtol=1e-4 atol=1e-8

            # For E(Cρ), unclipped channels keep Libxc's potentials and clipped
            # channels have zero derivative. This is the consistent caller-side form.
            clipped_fd = map(eachindex(point.rho)) do component
                _fd_derivative(point, :rho, component) do p
                    rho = max.(p.rho, func.density_threshold)
                    sum(rho) * only(evaluate(func; derivatives=0:0, p...).zk)
                end
            end
            active = point.rho .>= func.density_threshold
            @test vec(result.vrho) .* active ≈ clipped_fd rtol=1e-4 atol=1e-8
        end
    end
end

@testset "SCAN-family derivatives below τ_W" begin
    for identifier in (:mgga_c_scan, :mgga_c_r2scan)
        func = Functional(identifier; n_spin=1)
        rho, sigma = 0.1, 1e-3
        tau_w = sigma / (8rho)
        point = (rho=[rho], sigma=[sigma], tau=[0.5tau_w], lapl=nothing)
        below = evaluate(func; derivatives=0:2, point...)
        at_tau_w_point = merge(point, (tau=[tau_w],))
        at_tau_w = evaluate(func; derivatives=0:2, at_tau_w_point...)

        # Since 7.2.2, τ is raised to τ_W below it: the energy is frozen there
        # and vtau is zero. The σ-derivative nevertheless has to match the energy.
        @test only(below.zk) ≈ only(at_tau_w.zk) rtol=1e-12
        @test all(iszero, below.vtau)
        fd = _fd_derivative(point, :sigma, 1) do p
            sum(p.rho) * only(evaluate(func; derivatives=0:0, p...).zk)
        end
        @test only(below.vsigma) ≈ fd rtol=1e-4 atol=1e-10
    end
end

@testset "Known SCAN-family spin-polarized inconsistency below τ_W" begin
    rho = [0.05, 0.05]
    sigma = (2 * 0.01 * (3π^2)^(1 / 3) * 0.05^(4 / 3))^2
    point = (rho, sigma=fill(sigma, 3), tau=[1e-8, 1e-8], lapl=nothing)
    for identifier in (:mgga_c_scan, :mgga_c_r2scan)
        @testset "$identifier" begin
            func = Functional(identifier; n_spin=2)
            result = evaluate(func; derivatives=0:2, point...)
            @test all(iszero, result.vtau)

            # At τ/τ_W ≈ 0.003 the energy is consistent with vtau=0, but the
            # reported σ-potentials are not derivatives of that energy. Mixed-spin
            # components can be exactly twice the FD; same-spin components also
            # have the wrong magnitude. An upstream fix must promote these tests.
            for component in 1:3
                fd = _fd_derivative(point, :sigma, component) do p
                    sum(p.rho) * only(evaluate(func; derivatives=0:0, p...).zk)
                end
                @test_broken result.vsigma[component] ≈ fd rtol=1e-4 atol=1e-10
            end
        end
    end
end
