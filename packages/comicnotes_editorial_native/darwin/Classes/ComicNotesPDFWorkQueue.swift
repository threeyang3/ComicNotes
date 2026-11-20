import Foundation

/// Preserves operation order for each PDF while reserving a worker for work
/// that does not wait for authenticated byte ranges.
final class ComicNotesPDFWorkQueue {
  private struct Job {
    let lane: String
    let streaming: Bool
    let run: () -> Void
    let discard: (() -> Void)?
  }

  private let coordinator = DispatchQueue(label: "comicnotes.pdf.scheduling")
  private let workers = DispatchQueue(
    label: "comicnotes.pdf.workers", qos: .userInitiated, attributes: .concurrent
  )
  private let maximumWorkers = 3
  private let maximumStreaming = 2
  private var pending: [Job] = []
  private var active = Set<String>()
  private var streamingCount = 0

  func submit(lane: String, streaming: Bool, discard: (() -> Void)? = nil,
    run: @escaping () -> Void
  ) {
    coordinator.async {
      self.pending.append(Job(lane: lane, streaming: streaming, run: run, discard: discard))
      self.startReadyJobs()
    }
  }

  func cancelWaiting(lane: String, done: @escaping () -> Void) {
    coordinator.async {
      let cancelled = self.pending.filter { $0.lane == lane && $0.discard != nil }
      self.pending.removeAll { $0.lane == lane && $0.discard != nil }
      for job in cancelled { job.discard?() }
      done()
      self.startReadyJobs()
    }
  }

  private func startReadyJobs() {
    while active.count < maximumWorkers {
      // A later non-streaming job cannot overtake an earlier streaming job
      // in its own lane while the streaming quota is occupied.
      var seen = active
      guard let index = pending.firstIndex(where: {
        seen.insert($0.lane).inserted && (!$0.streaming || streamingCount < maximumStreaming)
      }) else { break }
      let job = pending.remove(at: index)
      active.insert(job.lane)
      if job.streaming { streamingCount += 1 }
      workers.async {
        job.run()
        self.coordinator.async {
          self.active.remove(job.lane)
          if job.streaming { self.streamingCount -= 1 }
          self.startReadyJobs()
        }
      }
    }
  }
}
