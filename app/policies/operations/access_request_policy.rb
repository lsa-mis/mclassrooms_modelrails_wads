module Operations
  # create? answers both admit and decline: each is a nested resource's create.
  class AccessRequestPolicy < BasePolicy
    def index?   = operator?
    def show?    = false
    def create?  = operator?
    def update?  = false
    def destroy? = false
  end
end
