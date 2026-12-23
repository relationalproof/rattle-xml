require "open3"
require "rbconfig"

root = File.expand_path("../..", __dir__)
vm = File.join(root, "build/rattleruby-xml")
compat = [vm, "-I", File.join(root, "compat/lib")]
compare = File.join(__dir__, "compare.rb")

def run!(*cmd)
  out, err, status = Open3.capture3(*cmd)
  abort "#{cmd.last} failed (#{status})\n#{err}" unless status.success?
  out
end

expected = run!(RbConfig.ruby, compare)
actual = run!(*compat, "-r", "rattle_xml", compare)
unless actual == expected
  i = expected.lines.zip(actual.lines).index { |a, b| a != b } || expected.lines.size
  abort "DOM mismatch at line #{i + 1}: expected #{expected.lines[i].inspect}, got #{actual.lines[i].inspect}"
end
puts "PASS RattleRuby and CRuby/Nokogiri agree on #{expected.lines.grep(/^Nokogiri::XML::/).length} DOM nodes"

rejected = run!(*compat, File.join(__dir__, "reject.rb"))
unless rejected == "invalid\n" * 15 + "unsupported\n" * 4 + "option\n" * 2 + "type\nfrozen\n"
  abort "Unexpected rejection or freeze results\n#{rejected}"
end
puts "PASS rejected token offsets, unsupported operations, options, types and read-only nodes"
