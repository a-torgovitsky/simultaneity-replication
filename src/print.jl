"""
    with_log_file(f, filepath)

Execute function `f` while logging to both console and a file.
Uses TeeLogger from LoggingExtras to capture all @info, @warn, etc. output.
The file logger uses a clean format (message + key-value pairs) without source locations.
"""
function with_log_file(f, filepath)
  open(filepath, "w") do logfile
    file_logger = FormatLogger(logfile) do io, args
      # Print the main message
      println(io, args.message)
      # Print any key-value pairs (for structured logging like @info "msg" key=val)
      for (k, v) in pairs(args.kwargs)
        println(io, "  $k = $v")
      end
    end
    console_logger = global_logger()
    tee_logger = TeeLogger(console_logger, file_logger)
    with_logger(tee_logger) do
      f()
    end
  end
end
