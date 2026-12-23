require "open3"
require "rbconfig"

root = File.expand_path("../..", __dir__)
vm = File.join(root, "build/rattleruby-xml")
compat = [vm, "-I", File.join(root, "compat/lib")]

def run!(*cmd)
  out, err, status = Open3.capture3(*cmd)
  abort "#{cmd.last} failed (#{status})\n#{err}" unless status.success?
  out
end

def compare!(compat, file)
  script = File.join(__dir__, file)
  expected = run!(RbConfig.ruby, script)
  actual = run!(*compat, "-r", "rattle_xml", script)
  unless actual == expected
    i = expected.lines.zip(actual.lines).index { |a, b| a != b } || expected.lines.size
    abort "#{file} mismatch at line #{i + 1}: expected #{expected.lines[i].inspect}, got #{actual.lines[i].inspect}"
  end
  expected.lines
end

nodes = compare!(compat, "compare.rb").grep(/^Nokogiri::XML::/).length
puts "PASS RattleRuby and CRuby/Nokogiri agree on #{nodes} DOM nodes"
queries = compare!(compat, "query.rb").grep(/^query /).length
puts "PASS #{queries} CSS and XPath queries, first hits and node identity"

rejected = run!(*compat, File.join(__dir__, "reject.rb"))
expected_errors = "invalid\n" * 15 + "unsupported\n" * 4 + "option\n" * 2 + "type\nfrozen\n"
expected_errors += "css\n" * 13 + "xpath\n" * 13 + "type\noption\noption\n"
unless rejected == expected_errors
  abort "Unexpected rejection or freeze results\n#{rejected}"
end
puts "PASS rejected token offsets, unsupported operations and selectors, options, types and read-only nodes"
