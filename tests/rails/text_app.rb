require "rails"
require "action_view/helpers/text_helper"
require_relative "initializers"

class SummaryView
  include ActionView::Helpers::TextHelper
end

class Summary
  def self.call(env)
    headers = { "content-type" => "text/plain" }
    return [404, headers, ["missing"]] unless env["PATH_INFO"] == "/summary"

    view = SummaryView.new
    [200, headers, [view.pluralize(2, "child") + " / " + view.truncate("hello world", length: 7)]]
  end
end

class TextApp < Rails::Application
  endpoint Summary
  config.root = Dir.pwd
  config.api_only = true
  config.eager_load = false
  config.logger = Logger.new(nil)
  config.secret_key_base = "local-test-only-" * 8
  config.after_initialize do
    raise "unexpected allowlist" unless SummaryView.sanitized_allowed_tags.include?("p")
    raise "unexpected allowlist" if SummaryView.sanitized_allowed_tags.include?("script")
  end
end

TextApp.initialize!
puts TextApp.initialized?
# Call the registered Rack endpoint directly. No routing or middleware here.
["/summary", "/missing"].each do |path|
  status, headers, body = TextApp.instance.endpoint.call({"REQUEST_METHOD" => "GET", "PATH_INFO" => path})
  puts [status, headers["content-type"], body.join].join(" ")
end
view = SummaryView.new
puts view.truncate("A&B < C", length: 20)
puts view.sanitize("").empty?
puts view.sanitize(nil).nil?
