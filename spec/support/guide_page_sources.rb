# frozen_string_literal: true

# Reads of the user-facing docs pages that the docs specs check.
module GuidePageSources
  def guide_page_source(page) = Rails.root.join("app/docs", "#{page}.md").read

  def guide_section_text(page, heading)
    guide_page_source(page)[/^#+ #{Regexp.escape(heading)}\n.*?(?=^#+ |\z)/m] || raise("no #{heading} in #{page}")
  end
end

RSpec.configure do |config|
  config.include GuidePageSources
end
