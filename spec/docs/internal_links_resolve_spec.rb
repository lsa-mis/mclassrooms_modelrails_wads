# frozen_string_literal: true

require "rails_helper"

# A moved or renamed doc fails here until every link to it is fixed in the same change.
RSpec.describe "links to docs pages" do
  def doc_page_names = Rails.root.glob("app/docs/{user,developer}/*.md").to_set { |path| "#{path.parent.basename}/#{path.basename('.md')}" }

  def files_citing_docs
    tracked_files.grep_v(%r{\A(spec|changelog\.d)/|\ACHANGELOG\.md\z})
      .map { |path| Rails.root.join(path) }.select { |path| path.file? && !path.binread.include?("\0") }
  end

  it "point at a page that exists, wherever the app cites a /docs/ path" do
    pages = doc_page_names
    broken = files_citing_docs.flat_map do |file|
      file.read.scan(%r{/docs/((?:user|developer)/[a-z0-9_-]+)(?![A-Za-z0-9_-])}).flatten
        .reject { |slug| pages.include?(slug) }
        .map { |slug| "#{file.relative_path_from(Rails.root)}: /docs/#{slug}" }
    end

    expect(broken).to be_empty, "links to missing docs pages:\n  #{broken.uniq.join("\n  ")}"
  end

  it "point at a page in the same guide, for a doc's relative links" do
    pages = doc_page_names
    broken = Rails.root.glob("app/docs/{user,developer}/*.md").flat_map do |file|
      guide = file.parent.basename.to_s
      file.read.scan(%r{\]\(([a-z0-9_-]+)(?:#[^)]*)?\)}).flatten
        .reject { |slug| pages.include?("#{guide}/#{slug}") }
        .map { |slug| "#{file.relative_path_from(Rails.root)}: (#{slug})" }
    end

    expect(broken).to be_empty, "relative links to missing docs pages:\n  #{broken.uniq.join("\n  ")}"
  end

  it "sees the links it checks" do
    expect(files_citing_docs.sum { |file| file.read.scan(%r{/docs/(?:user|developer)/}).size }).to be > 100
  end
end
