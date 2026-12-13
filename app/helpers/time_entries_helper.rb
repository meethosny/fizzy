module TimeEntriesHelper
  def time_duration(seconds)
    format("%dh %02dm", seconds / 3600, seconds / 60 % 60)
  end

  def timer_frame_data
    {
      controller: "elapsed-time",
      action: "visibilitychange@document->elapsed-time#reload turbo:before-cache@document->elapsed-time#beforeCache turbo:submit-end->elapsed-time#check"
    }
  end
end
