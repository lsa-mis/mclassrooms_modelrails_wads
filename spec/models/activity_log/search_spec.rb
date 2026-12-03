require "rails_helper"

RSpec.describe ActivityLog::Search do
  # The operator's reach, as the controller passes it: a relation, never a
  # predicate (User#operated_workspaces).
  def search_for(query, reach: Workspace.kept)
    described_class.resolve(query, reach: reach)
  end

  it "is blank and matches nothing without a query" do
    search = search_for("   ")

    expect(search).to be_blank
    expect(search).not_to be_matched
    expect(search.users).to be_empty
    expect(search.workspaces).to be_empty
    expect(search.projects).to be_empty
  end

  it "matches an email address exactly, whatever its case" do
    person = create(:user, email_address: "priya@example.com")
    create(:user, email_address: "other@example.com")

    search = search_for("  PRIYA@example.com ")

    expect(search).to be_matched
    expect(search.users.map(&:id)).to eq([ person.id ])
  end

  # The ledger owes the operator the difference between "matched nothing" and "blank".
  it "treats an address that is nobody's as unmatched, not blank" do
    create(:user, email_address: "priya@example.com")

    search = search_for("nobody@example.com")

    expect(search).not_to be_matched
    expect(search).not_to be_blank
  end

  it "matches every user who shares a first name, and nobody else" do
    nair = create(:user, first_name: "Priya", last_name: "Nair")
    patel = create(:user, first_name: "Priya", last_name: "Patel")
    create(:user, first_name: "Quinn", last_name: "Zeleny")

    search = search_for("priya")

    expect(search.users.map(&:id)).to contain_exactly(nair.id, patel.id)
  end

  it "matches a fragment of a last name, whatever its case" do
    nair = create(:user, first_name: "Priya", last_name: "Nair")

    search = search_for("NAI")

    expect(search.users.map(&:id)).to include(nair.id)
  end

  it "matches a fragment spanning the first and last name" do
    nair = create(:user, first_name: "Priya", last_name: "Nair")
    create(:user, first_name: "Priya", last_name: "Patel")

    search = search_for("ya na")

    expect(search.users.map(&:id)).to eq([ nair.id ])
  end

  it "caps the users a broad query can return" do
    stub_const("User::Search::RESULT_LIMIT", 2)
    3.times { |n| create(:user, first_name: "Zeph#{n}", last_name: "Quilling") }

    search = search_for("quilling")

    expect(search.users.size).to eq(2)
  end

  it "does not search names on an instance over the name limit, and says so" do
    create(:user, first_name: "Priya", last_name: "Nair")
    stub_const("User::Search::NAME_SEARCH_LIMIT", 0)

    search = search_for("priya")

    expect(search).to be_names_skipped
    expect(search.users).to be_empty
  end

  # The exact-email lookup is SQL, not a decrypt pass.
  it "still matches an exact email on an instance over the name limit" do
    person = create(:user, first_name: "Priya", last_name: "Nair", email_address: "priya@example.com")
    stub_const("User::Search::NAME_SEARCH_LIMIT", 0)

    search = search_for("priya@example.com")

    expect(search.users.map(&:id)).to eq([ person.id ])
  end

  it "says names were skipped over the limit even with nothing in reach" do
    create(:user, first_name: "Priya", last_name: "Nair")
    stub_const("User::Search::NAME_SEARCH_LIMIT", 0)

    search = search_for("priya", reach: Workspace.none)

    expect(search).to be_names_skipped
  end

  it "does not report skipped names on an instance under the limit" do
    create(:user)

    search = search_for("anything")

    expect(search).not_to be_names_skipped
  end

  it "matches a workspace by a name fragment" do
    acme = create(:workspace, name: "Acme Robotics")
    create(:workspace, name: "Beta Works")

    search = search_for("robot")

    expect(search.workspaces.map(&:id)).to eq([ acme.id ])
  end

  it "matches a workspace by its exact slug" do
    acme = create(:workspace, name: "Acme Robotics")
    create(:workspace, name: "Beta Works")

    search = search_for(acme.slug)

    expect(search.workspaces.map(&:id)).to eq([ acme.id ])
  end

  it "leaves a workspace outside the reach out of the result, whatever its name says" do
    create(:workspace, name: "Acme Robotics")
    beta = create(:workspace, name: "Beta Works")

    search = search_for("robot", reach: Workspace.where(id: beta.id))

    expect(search.workspaces).to be_empty
  end

  it "treats a query as text, never as a LIKE pattern" do
    create(:workspace, name: "Acme Robotics")
    literal = create(:workspace, name: "Ac_e Robotics")

    search = search_for("ac_e")

    expect(search.workspaces.map(&:id)).to eq([ literal.id ])
  end

  it "matches a project by name" do
    launch = create(:project, name: "Launch plan")
    create(:project, name: "Launch elsewhere")

    search = search_for("launch plan")

    expect(search.projects.map(&:id)).to eq([ launch.id ])
  end

  it "leaves a project outside the reach out of the result" do
    acme = create(:workspace, name: "Acme Robotics")
    beta = create(:workspace, name: "Beta Works")
    launch = create(:project, workspace: acme, name: "Launch plan")
    create(:project, workspace: beta, name: "Launch elsewhere")

    search = search_for("launch", reach: Workspace.where(id: acme.id))

    expect(search.projects.map(&:id)).to eq([ launch.id ])
  end
end
