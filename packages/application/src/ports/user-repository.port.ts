import { Result } from '@wealthnest/shared';
import {
  CompleteOnboardingInput,
  OnboardingStatus,
  SaveOnboardingDraftInput,
  UserFinancialProfile,
  UserId,
  UserPreferences,
  UserProfile,
} from '@wealthnest/domain';

export interface CompleteOnboardingResult {
  readonly householdId?: string;
  readonly householdRole?: string;
  readonly onboardingStatus: OnboardingStatus;
  readonly onboardingVersion: number;
  readonly onboardingCompletedAt?: string;
}

export interface UserRepositoryPort {
  getById(id: UserId): Promise<Result<UserProfile | null>>;
  save(user: UserProfile): Promise<Result<void>>;
  updatePreferences(
    id: UserId,
    preferences: Partial<UserPreferences>
  ): Promise<Result<UserProfile>>;
  saveOnboardingDraft?(
    id: UserId,
    draft: SaveOnboardingDraftInput
  ): Promise<Result<OnboardingStatus>>;
  completeOnboarding?(
    id: UserId,
    input: CompleteOnboardingInput
  ): Promise<Result<CompleteOnboardingResult>>;
  updateFinancialProfile?(
    id: UserId,
    profile: Partial<UserFinancialProfile>
  ): Promise<Result<UserFinancialProfile>>;
}
