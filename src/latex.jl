# Page, font and table size of the paper, for standalone previews of its tables
function _paper_table_meta()
  (
    classoptions = "letterpaper, 12pt",
    geometry = "left=.85in, right=.85in, top=.9in, bottom=.9in",
    preamble = "\\usepackage[T1]{fontenc}\n\\usepackage{lmodern}\n" *
               "\\usepackage{amsmath}\n",
    fontsize = :footnotesize,
  )
end

function _table_runner(
  table_gen::Function,
  results::DataFrame,
  filepath::AbstractString;
  standalone::Union{Nothing,Symbol} = nothing,
  preamble::String = "",
  caption::Union{Nothing,String} = nothing,
  label::Union{Nothing,String} = nothing,
  notes::Union{Nothing,String} = nothing,
  fontsize::Union{Nothing,Symbol} = nothing,
  classoptions::String = "",
  geometry::String = "margin=1in",
)
  open(filepath, "w") do io
    if standalone !== nothing
      println(io, "\\documentclass[$classoptions]{article}")
      println(io, "\\usepackage{booktabs}")
      println(io, "\\usepackage{array}")
      println(io, "\\usepackage{amssymb}")
      standalone === :table && println(io, "\\usepackage{caption}")
      println(io, "\\usepackage[$geometry]{geometry}")
      isempty(preamble) || print(io, preamble)
      println(io, "\\begin{document}")
      println(io, "\\thispagestyle{empty}")
    end

    if standalone === :center
      println(io, "\\begin{center}")
      table_gen(results, io)
      println(io, "\\end{center}")
    elseif standalone === :table
      println(io, "\\begin{table}[!htbp]")
      println(io, "\\centering")
      caption !== nothing && println(io, "\\caption{$caption}")
      label !== nothing && println(io, "\\label{$label}")
      fontsize !== nothing && println(io, "\\$(fontsize)")
      table_gen(results, io)
      if notes !== nothing
        # notes as in the paper: full text width, footnotesize, italic
        println(io)
        println(io, "\\medskip")
        println(io)
        println(io, "\\begin{minipage}[t]{\\linewidth}")
        println(io, "\\footnotesize")
        println(io, "\\itshape")
        println(io, "Notes: $notes")
        println(io, "\\end{minipage}")
      end
      println(io, "\\end{table}")
    else
      table_gen(results, io)
    end

    standalone !== nothing && println(io, "\\end{document}")
  end
end

function compile_latex(texfile::String)
  cmd = `pdflatex -interaction=nonstopmode -output-directory=$(dirname(texfile)) $texfile`
  try
    run(pipeline(cmd, stdout = devnull, stderr = devnull))  # silence
    println("✔ Successfully compiled $(basename(texfile))")
  catch e
    # Rerun with full output if error
    println(
      "✘ LaTeX compilation failed for $(basename(texfile)), rerunning with output...",
    )
    run(cmd)
    rethrow(e)
  end
end
