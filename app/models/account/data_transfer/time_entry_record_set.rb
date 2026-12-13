class Account::DataTransfer::TimeEntryRecordSet < Account::DataTransfer::RecordSet
  def initialize(account)
    super(account: account, model: TimeEntry)
  end

  private
    def export_record(record)
      record.assign_attributes(record.ending) if record.running?
      super
    end

    def load(file_path)
      super.tap do |data|
        unless data["ended_at"].is_a?(String) && model.type_for_attribute("ended_at").cast(data["ended_at"])
          raise IntegrityError, "Cannot import a running timer"
        end
      end
    end
end
