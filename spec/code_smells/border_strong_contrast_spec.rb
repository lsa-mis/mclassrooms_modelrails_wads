# frozen_string_literal: true

require "rails_helper"

# border-strong is the only boundary of every form control, so it meets 3:1 (WCAG 1.4.11) on the
# worst ground in each theme. axe cannot see this (modelrails_ui#257).
RSpec.describe "Code smell: border-strong clears the non-text contrast floor" do
  include ContrastMath

  # slate-100 is the page and the sunken wells in light; slate-800 is the raised surface in dark.
  def worst_ground(theme)
    theme == :light ? oklch_to_rgb(96.8, 0.007, 247.896) : oklch_to_rgb(27.9, 0.041, 260.031)
  end

  it "finds a light and a dark border-strong override" do
    expect(token_values(brand_css, "border-strong").size).to eq(2)
  end

  %i[light dark].each do |theme|
    it "keeps the #{theme}-theme border-strong at 3:1 on the worst ground" do
      ratio = contrast_ratio(token_rgb(brand_css, "border-strong", theme), worst_ground(theme))

      expect(ratio).to be >= 3.0, "--color-border-strong measures #{ratio.round(2)}:1 in #{theme}"
    end
  end
end
