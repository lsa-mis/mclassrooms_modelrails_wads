# frozen_string_literal: true

require "rails_helper"

# A fork that brands the header sets the whole chrome family in _brand.css; measured here.
RSpec.describe "Code smell: a branded header clears the contrast floors" do
  include ContrastMath

  def brand_css = File.read(Rails.root.join("app/assets/tailwind/tokens/_brand.css"))

  def semantic_css = File.read(Rails.root.join("app/assets/tailwind/tokens/_semantic.css"))

  def text_tokens = %w[on-chrome on-chrome-strong on-chrome-muted on-chrome-hover]

  def mark_tokens = %w[chrome-mark chrome-focus]

  # The brand may set one value for both themes; a second occurrence is the dark one.
  def chrome_rgb(css, name, theme)
    found = token_values(css, name)
    return nil if found.empty?

    oklch_to_rgb(*(theme == :dark ? found.fetch(1, found.first) : found.first))
  end

  def violations(css)
    return [] if token_values(css, "chrome").empty?

    %i[light dark].flat_map do |theme|
      chrome = chrome_rgb(css, "chrome", theme)
      (text_tokens + mark_tokens).filter_map do |name|
        color = chrome_rgb(css, name, theme)
        next "--color-#{name} is not set; a branded chrome needs the whole family" unless color

        floor = text_tokens.include?(name) ? ContrastMath::AAA_TEXT_FLOOR : ContrastMath::NON_TEXT_FLOOR
        ratio = contrast_ratio(color, chrome)
        "#{theme} --color-#{name} is #{ratio}:1 on --color-chrome, under #{floor}:1" if ratio < floor
      end
    end.uniq
  end

  it "catches a chrome whose text sinks into it" do
    css = ":root { --color-chrome: oklch(27.1% 0.080 251.6); " \
          "--color-on-chrome: oklch(35% 0.080 251.6); }"

    expect(violations(css)).to include(a_string_matching(/light --color-on-chrome is .* under 7.0:1/))
    expect(violations(css)).to include(a_string_matching(/--color-chrome-focus is not set/))
  end

  it "holds whatever chrome the brand file sets to AAA text and 3:1 marks" do
    found = violations(brand_css)

    expect(found).to be_empty, found.join("\n")
  end

  it "defaults every chrome token to a semantic token the suite already measures" do
    {
      "chrome" => "surface-raised", "chrome-border" => "border",
      "on-chrome" => "text-body", "on-chrome-strong" => "text-heading",
      "on-chrome-muted" => "text-muted", "on-chrome-hover" => "interactive-hover",
      "chrome-mark" => "on-chrome-strong", "chrome-focus" => "interactive-focus"
    }.each do |chrome, base|
      expect(semantic_css).to match(/--color-#{chrome}:\s*var\(--color-#{base}\);/),
        "--color-#{chrome} should default to var(--color-#{base}) so an unbranded header is today's"
    end
  end

  # _brand.css loads before _semantic.css, so a default at :root's specificity would beat the brand.
  it "declares the chrome defaults at zero specificity" do
    semantic = semantic_css
    defaults = semantic[/^:where\(:root\)\s*\{[^}]*\}/m].to_s

    expect(defaults).to include("--color-chrome:"), "the chrome defaults belong in a :where(:root) block"
    expect(semantic.sub(defaults, "")).not_to match(/--color-(on-)?chrome[\w-]*:/),
      "a chrome default outside :where(:root) outranks _brand.css, which loads first"
  end
end
