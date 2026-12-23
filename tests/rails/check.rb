# Run with the same CRuby installation as RattleRuby's Rails tests.
require "open3"
require "tmpdir"
require "fileutils"

RATTLE = File.expand_path("../../../rattle/rattle", __dir__)
RR = File.join(RATTLE, "examples/rattleruby")
VM = File.expand_path(ENV.fetch("RATTLERUBY", File.join(RATTLE, "bazel-bin/examples/rattleruby/rattleruby.openssl")))
COMPAT = File.expand_path("../../compat/lib", __dir__)
APP = File.join(RR, "rails/app.rb")
TEXT = File.join(__dir__, "text_app.rb")
MISSING = "uncaught exception: cannot load such file -- nokogiri/nokogiri"

def check(condition, message)
  abort "FAIL #{message}" unless condition
end

def run!(*cmd)
  out, err, status = Open3.capture3(*cmd)
  check(status.success?, "#{cmd.last} (#{status})\n#{err}")
  out
end

def baseline(vm, args, file, prefix)
  out, err, status = Open3.capture3(vm, *args, file)
  check(status.exitstatus == 1 && err.lines.map(&:strip).include?(MISSING) && out == prefix,
        "unexpected baseline for #{file}\n#{out.lines.last(5).join}#{err}")
end

# A method name alone is too broad to identify a known failure. Check the
# same VM with no load paths and require the default-encoding control to pass.
def encoding_failure?(ruby, vm, err)
  message = "uncaught exception: undefined method 'encode!'\nrattleruby: unhandled Ruby exception\n"
  return false unless err.end_with?(message)

  probe = File.join(__dir__, "encode.rb")
  check(run!(ruby, probe) == "xml\nxml\n", "CRuby String#encode! control")
  out, error, status = Open3.capture3(vm, probe)
  status.exitstatus == 1 && out == "xml\n" && error == message
end

def adapter_failure?(error, reason)
  message = "uncaught exception: Error loading the 'sqlite3' Active Record adapter. " \
            "Missing a gem it depends on? #{reason}\nrattleruby: unhandled Ruby exception\n"
  error.end_with?(message)
end

def check_routing(ruby, vm, enabled)
  routed = File.join(RR, "rails/routed_json.rb")
  expected = run!(ruby, routed)
  check(expected.lines.map { |line| line.split.first } == %w[200 404 200], "CRuby routed JSON")
  check(run!(vm, *enabled, routed) == expected, "routed JSON differs from CRuby")
  puts "PASS RoutingApp 200/404/200 through Rails routes and controllers match CRuby"
end

strict = ARGV.delete("--require-full-boot")
abort "usage: check.rb [--require-full-boot]" unless ARGV.empty?
check(File.executable?(VM), "build //examples/rattleruby:rattleruby.openssl or set RATTLERUBY")
ENV["RAILS_ENV"] = "test"
ENV["DATABASE_URL"] = "sqlite3::memory:"

Dir.mktmpdir("rattlexml-rails") do |dir|
  Dir.chdir(dir) do
    # Both runs use the same binary even if the sibling project is rebuilding.
    vm = File.join(dir, "vm")
    FileUtils.cp(VM, vm)
    ruby = RbConfig.ruby
    discover = <<~'RUBY'
      gem "sqlite3", ">= 2.1"
      versions = Gem.loaded_specs.transform_values { |spec| spec.version.to_s }
      File.write("activated_versions.rb", "module Gem\n  ACTIVATED_VERSIONS = #{versions.inspect}.freeze\nend\n")
      load ARGV.fetch(0)
      File.write("paths", $LOAD_PATH.join("\n"))
    RUBY
    notes = run!(ruby, "-e", discover, APP)
    check(notes == <<~OUTPUT, "CRuby Rails + SQLite reference")
      200 application/json {"id":1,"title":"Rattle"}
      404 application/json {"error":"missing"}
    OUTPUT

    # Mirror RattleRuby's opt-in load paths and single-threaded Map preload.
    File.write("gem_paths.rb", <<~RUBY)
      require "rbconfig"
      RbConfig::CONFIG["rubylibdir"] = #{RbConfig::CONFIG.fetch("rubylibdir").dump}
      module Gem
        def self.path
          #{Gem.path.inspect}
        end
        def self.default_dir
          #{Gem.default_dir.dump}
        end
      end
    RUBY
    dirs = %w[ripper forwardable net time temp native].map { |name| File.join(RR, name, "lib") }
    dirs << File.join(RR, "lib")
    dirs.concat(File.readlines("paths", chomp: true))
    args = dirs.flat_map { |path| ["-I", path] }
    args += ["-I", dir, "-r", "gem_paths", "-r", "rubygems/version", "-I", File.join(RR, "rails"), "-r", "map_default"]
    enabled = ["-I", COMPAT, *args]

    baseline(vm, args, TEXT, "")
    ref = run!(ruby, TEXT)
    check(ref.lines.count("completed\n") == 55 && ref.end_with?(<<~OUTPUT), "CRuby text app")
      true
      200 text/plain 2 children / hell...
      404 text/plain missing
      A&amp;B &lt; C
      true
      true
    OUTPUT
    check(run!(vm, *enabled, TEXT) == ref, "text app differs from CRuby")
    puts "PASS TextApp 55/55 initializers, direct Rack endpoint and Action View match CRuby"

    rejected = run!(vm, *enabled, File.join(__dir__, "reject.rb"))
    check(rejected == "rejected\n" * 10, "expected 10 unsupported operations")
    puts "PASS 10 parser and sanitizer calls explicitly rejected"

    # Keep the complete application intact. Only add logging before initialize!.
    source = File.read(APP)
    marker = "ProbeApp.initialize!"
    check(source.include?(marker), "ProbeApp initialization boundary changed")
    trace = File.join(dir, "trace.rb")
    File.write(trace, source.sub(marker) { File.read(File.join(__dir__, "initializers.rb")) + marker })
    ref = run!(ruby, trace)
    prefix = ref.lines.first(221).join
    check(ref.lines.count("completed\n") == 116 && prefix.end_with?("finisher_hook\n") &&
          ref.end_with?(notes), "unexpected ProbeApp trace on CRuby")
    baseline(vm, args, trace, prefix)
    puts "BASELINE ProbeApp 110/116, finisher_hook cannot load nokogiri/nokogiri"
    out, err, status = Open3.capture3(vm, *enabled, trace)
    initialized = ref.delete_suffix(notes)
    if status.success? && out == ref
      puts "PASS ProbeApp 116/116 and SQLite responses match CRuby"
      check_routing(ruby, vm, enabled)
    elsif status.exitstatus == 1 && out == initialized && adapter_failure?(err, "cannot activate gem -- sqlite3")
      puts "PASS ProbeApp 116/116 initializers match CRuby"
      puts "PENDING SQLite gem activation with the original load paths"
      check_routing(ruby, vm, enabled)

      # Retry with RattleRuby's optional version check against the gems
      # activated by CRuby. A native extension must still load on its own.
      out, err, status = Open3.capture3(vm, *enabled, "-r", "activated_gems", trace)
      if status.success? && out == ref
        puts "PASS SQLite responses match CRuby with activated gem versions"
      elsif status.exitstatus == 1 && out == initialized &&
            adapter_failure?(err, "cannot load such file -- sqlite3/sqlite3_native")
        puts "PENDING SQLite needs sqlite3/sqlite3_native after gem activation"
      else
        abort "Unexpected activated SQLite result (#{status})\n#{out.lines.last(8).join}#{err}"
      end
      # Strict mode requires the original profile to return both responses.
      exit 1 if strict
    else
      pending = if err.include?("/action_view/helpers/active_model_helper.rb") &&
                   err.include?('near token 71 "error_wrapping"') && err.include?("rattleruby: expected expression")
                  "active_model_helper.rb (error_wrapping)"
                elsif err.include?("/action_view/helpers/date_helper.rb") &&
                      err.include?('near token 256 "unless"') && err.include?("rattleruby: expected newline or ';' after statement")
                  "date_helper.rb (unless)"
                elsif encoding_failure?(ruby, vm, err)
                  "String#encode! (reproduced separately with UTF-8 default_internal)"
                end
      unless status.exitstatus == 1 && out == prefix && pending
        abort "Unexpected ProbeApp result (#{status})\n#{out.lines.last(8).join}#{err}"
      end
      abort "FAIL ProbeApp 110/116, finisher_hook reaches #{pending}. Expected all 116 initializers."
    end
  end
end
