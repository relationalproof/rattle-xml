# Reproduce the zero-argument String#encode! used by Action View, without
# loading Rails, the Nokogiri adapter or any gems.
text = (+"xml").force_encoding(Encoding::UTF_8)
puts text.encode!
Encoding.default_internal = Encoding::UTF_8
puts text.encode!
