# Instrument the original implementation without changing its return value.
class Rails::Initializable::Initializer
  alias_method :run_without_trace, :run
  def run(*args)
    puts name
    result = run_without_trace(*args)
    puts :completed
    result
  end
end
