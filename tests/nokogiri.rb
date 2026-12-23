# Run after ./check.sh with a Ruby installation that includes Nokogiri.
require "nokogiri"
require "open3"

binary = File.expand_path("../bazel-bin/cli/escape_text", __dir__)
samples = {
  empty: "",
  markup: "<tag> & \"quotes\" 'quotes' ]]>",
  entity: "&amp; &#13; &lt;",
  whitespace: "\r\n\t\r",
  unicode: "中文 & café <🌱>",
  across_reads: ("a" * 8191) + "🌱]]>" + ("&" * 9000),
}
samples.each do |name, raw|
  escaped, status = Open3.capture2(binary, stdin_data: raw)
  raise "#{name}: process failed with #{status}" unless status.success?
  doc = Nokogiri::XML("<root>#{escaped}</root>") { |cfg| cfg.strict.nonet }
  raise "#{name}: unexpected markup" unless doc.root.children.all?(&:text?)
  raise "#{name}: text changed" unless doc.root.text == raw
end
puts "Nokogiri #{Nokogiri::VERSION} round trips passed (#{samples.size})"
