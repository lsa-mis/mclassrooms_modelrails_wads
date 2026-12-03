require "rails_helper"

# The connected database is pointed at an empty file, so a task that dumped it
# instead of migrating a scratch one would write an empty schema.
RSpec.describe "db:schema:regenerate", type: :task do
  def regenerated_schema_path
    Rails.root.join("tmp/regenerated_schema_#{ENV.fetch('TEST_ENV_NUMBER', '')}.rb")
  end

  def empty_db_path
    Rails.root.join("tmp/regenerate_empty_#{ENV.fetch('TEST_ENV_NUMBER', '')}.sqlite3")
  end

  after { FileUtils.rm_f([ regenerated_schema_path, empty_db_path ]) }

  it "writes db/schema.rb from db/migrate alone, byte for byte what the checkout commits" do
    env = { "SCHEMA" => regenerated_schema_path.to_s, "DATABASE_URL" => "sqlite3:#{empty_db_path}" }

    log = IO.popen(env, [ Rails.root.join("bin/rails").to_s, "db:schema:regenerate" ], err: [ :child, :out ], &:read)

    expect($?.exitstatus).to eq(0), "db:schema:regenerate failed:\n#{log}"
    expect(regenerated_schema_path.read).to eq(Rails.root.join("db/schema.rb").read)
  end
end
