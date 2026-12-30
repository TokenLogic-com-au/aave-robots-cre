/// Failure codes of the shared helpers, for alerts and tests to match on.
export type RobotErrorCode =
  | 'CHECK_UPKEEP_FAILED'
  | 'ESTIMATE_REVERTED'
  | 'EXCEEDS_WRITE_QUOTA'
  | 'WRITE_FAILED'
  | 'REPORT_REVERTED';

/// Error the shared helpers throw. The message starts with the label and the code, as CRE records
/// the message of a failed run.
export class RobotError extends Error {
  readonly code: RobotErrorCode;

  constructor(code: RobotErrorCode, label: string, detail: string) {
    super(`[${label}] ${code}: ${detail}`);
    this.name = 'RobotError';
    this.code = code;
  }
}
