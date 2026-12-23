function fishdgp(asm; qrange = (4, 12), oss = false)
  data = fish_data()
  copr = ConditionalProbability(data)
  db = DiscreteBasis(copr)

  imorder = get_imorder(copr, db.zsupp)
  prange = (minimum(p(copr.supp)), maximum(p(copr.supp)))
  qbounds = qrange # qbounds are prior on E[Q^{d}(p)]
  modelargs = Dict(
    :imorder => imorder,
    :qrange => qrange,
    :prange => prange,
    :qbounds => qbounds,
  )
  dp = fitmodel(copr, asm; oss = oss, modelargs...)
  copr_dgp = ConditionalProbability(dp)
  db = DiscreteBasis(copr_dgp)

  return dp, copr_dgp, db, modelargs
end
