using Test
using Libxc

@testset "Density below threshold skips evaluation" begin
    threshold = 1e-6
    func = Functional(:gga_x_pbe; n_spin=2)
    previous = func.density_threshold
    try
        func.density_threshold = threshold
        below = (rho=reshape([0.4threshold, 0.4threshold], 2, 1),
                 sigma=reshape([0.1, 0.04, 0.08], 3, 1), tau=nothing, lapl=nothing)
        above = (rho=reshape([2threshold, 3threshold], 2, 1),
                 sigma=below.sigma, tau=nothing, lapl=nothing)
        result = evaluate(func; derivatives=0:2, below...)
        @test all(name -> all(iszero, result[name]), keys(result))
        @test !iszero(only(evaluate(func; derivatives=0:2, above...).zk))
    finally
        func.density_threshold = previous
    end
end

@testset "Density-gradient threshold clamps inputs consistently" begin
    threshold = 1e-3
    func = Functional(:gga_x_pbe; n_spin=2)
    previous = func.sigma_threshold
    try
        func.sigma_threshold = threshold
        # Libxc.jl's sigma argument is |∇ρ|²; the C threshold applies to |∇ρ|.
        sigma_at_threshold = threshold^2
        common = (rho=reshape([0.2, 0.13], 2, 1), tau=nothing, lapl=nothing)
        below = (; common..., sigma=reshape(sigma_at_threshold .* [0.5, 0.1, 0.4], 3, 1))
        clamped = (; common..., sigma=reshape(fill(sigma_at_threshold, 3), 3, 1))
        test_evaluate_approxeq(
            evaluate(func; derivatives=0:2, below...),
            evaluate(func; derivatives=0:2, clamped...))
    finally
        func.sigma_threshold = previous
    end
end

@testset "Kinetic-energy-density threshold clamps inputs consistently" begin
    threshold = 0.01
    func = Functional(:mgga_x_scan; n_spin=1)
    previous = func.tau_threshold
    try
        func.tau_threshold = threshold
        common = (rho=reshape([0.2], 1, 1), sigma=reshape([0.001], 1, 1), lapl=nothing)
        # Both points are above τ_W = σ/(8ρ) = 0.000625, isolating the explicit
        # tau_threshold clamp from the separate τ_W branch of the SCAN kernel.
        below = (; common..., tau=reshape([0.5threshold], 1, 1))
        clamped = (; common..., tau=reshape([threshold], 1, 1))
        test_evaluate_approxeq(
            evaluate(func; derivatives=0:2, below...),
            evaluate(func; derivatives=0:2, clamped...))
    finally
        func.tau_threshold = previous
    end
end

@testset "Known SCAN-family σ-threshold clamp inconsistency" begin
    threshold = 1e-3
    for identifier in (:mgga_c_scan, :mgga_c_r2scan, :mgga_c_lak)
        @testset "$identifier" begin
            func = Functional(identifier; n_spin=2)
            previous = func.sigma_threshold
            try
                func.sigma_threshold = threshold
                sigma_at_threshold = threshold^2
                common = (rho=reshape([0.08, 0.05], 2, 1),
                          tau=reshape([0.001, 0.0012], 2, 1),
                          lapl=reshape([0.02, -0.01], 2, 1))
                below = (; common...,
                         sigma=reshape(sigma_at_threshold .* [0.5, 0.05, 0.8], 3, 1))
                clamped = (; common..., sigma=reshape(fill(sigma_at_threshold, 3), 3, 1))
                result = evaluate(func; derivatives=0:2, below...)
                reference = evaluate(func; derivatives=0:2, clamped...)

                # All three σ components below the active C clamp should give the
                # same outputs as σ = threshold². These correlation kernels instead
                # retain the actual sub-threshold inputs in their energies and
                # derivative blocks. An upstream fix must promote these tests.
                test_evaluate_approxeq(result, reference;
                                       rtol=1e-9, atol=0.0, broken=true)
            finally
                func.sigma_threshold = previous
            end
        end
    end
end
