class User
  Role = Data.define(:id, :name, :description) do
    include ActiveModel::Conversion
    extend ActiveModel::Naming

    self::ALL = [
      new(0, :super_admin, "Can assign other users admin"),
      new(1, :admin, "Can do everything except assign or remove admin"),
      new(10, :fraud_lead, "Senior fraud team member"),
      new(2, :fraud_dept, "Can issue negative payouts, cancel grants & shop orders, but not reject or ban users; access to Blazer; access to read-only admin User w/o PII"),
      new(13, :fraud_fraud_squad_squad, "Everything fraud_dept can do, plus the unified fraud review dashboard: integrity checks, shop orders and fraud flags, per person"),
      new(3, :project_certifier, "Approve/reject if project work meets Shipwright standards"),
      new(14, :hardware_permanent_rejection_manager, "Auto-approve own hardware permanent rejection nominations and approve/deny other reviewers' nominations; requires existing review access to nominate"),
      new(4, :guardian_of_integrity, "Can approve/reject projects for YSWS DB"),
      new(5, :fulfillment_person, "Can approve/reject/on-hold shop orders, fulfill them, and see addresses; access to read-only admin User w/ pII"),
      new(6, :helper, "Support team with read-only access to users (no PII), projects, shop orders and vote data"),
      new(7, :shop_manager, "Can create/edit draft shop items and view orders without PII"),
      new(8, :mission_reviewer, "Can review submissions for any mission across the platform"),
      new(9, :raffle_admin, "Can manage the referral raffle: weeks, draws, participants, and referrals"),
      new(11, :workshop_manager, "Can create and manage workshops and see their RSVPs and attendees"),
      new(12, :nda_helper, "NDA-covered helper with read-only access to some data that requires NDA"),
      new(15, :vote_manager, "Can look up users (no PII), see their votes and the voting dashboards, and grant or remove their unlimited voting")
    ].freeze

    self::SLUGGED = self::ALL.index_by(&:name).freeze
    self::ALL_SLUGS = self::SLUGGED.keys.freeze

    class << self
      def all = self::ALL

      def slugged = self::SLUGGED

      def all_slugs = self::ALL_SLUGS

      def find(slug) = self::SLUGGED.fetch(slug.to_sym)

      alias_method :[], :find
    end

    def to_param = name

    def persisted? = true
  end
end
