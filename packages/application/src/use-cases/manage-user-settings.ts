import { Result, ok, err, isOk } from '@wealthnest/shared';
import {
  CompleteOnboardingInput,
  DEFAULT_USER_PREFERENCES,
  OnboardingStatus,
  SaveOnboardingDraftInput,
  UserFinancialProfile,
  UserId,
  UserPreferences,
  UserProfile,
  validateCompleteOnboardingInput,
} from '@wealthnest/domain';
import {
  CompleteOnboardingResult,
  UserRepositoryPort,
} from '../ports/user-repository.port.js';

export class ManageUserSettingsUseCase {
  constructor(private readonly userRepo: UserRepositoryPort) {}

  async getUserProfile(userId: string): Promise<Result<UserProfile>> {
    try {
      const res = await this.userRepo.getById(userId as UserId);
      if (isOk(res) && res.value) {
        return ok(res.value);
      }

      // Default fallback profile for demo / initial state
      const fallback: UserProfile = {
        id: userId as UserId,
        email: 'user@wealthnest.local',
        displayName: 'WealthNest User',
        defaultCurrency: 'INR',
        preferences: DEFAULT_USER_PREFERENCES,
        onboardingStatus: 'completed',
        onboardingVersion: 1,
        createdAt: new Date().toISOString(),
      };
      return ok(fallback);
    } catch (e: any) {
      return err(new Error(e?.message || 'Failed to retrieve user profile'));
    }
  }

  async updateDisplayName(userId: string, displayName: string): Promise<Result<UserProfile>> {
    try {
      const profileRes = await this.getUserProfile(userId);
      if (!isOk(profileRes)) return profileRes;

      const updated: UserProfile = {
        ...profileRes.value,
        displayName: displayName.trim(),
        updatedAt: new Date().toISOString(),
      };

      const saveRes = await this.userRepo.save(updated);
      if (!isOk(saveRes)) return err(saveRes.error);

      return ok(updated);
    } catch (e: any) {
      return err(new Error(e?.message || 'Failed to update display name'));
    }
  }

  async updatePreferences(
    userId: string,
    partialPrefs: Partial<UserPreferences>
  ): Promise<Result<UserProfile>> {
    try {
      const profileRes = await this.getUserProfile(userId);
      if (!isOk(profileRes)) return profileRes;

      const current = profileRes.value;
      const mergedPrefs: UserPreferences = {
        ...(current.preferences || DEFAULT_USER_PREFERENCES),
        ...partialPrefs,
      };

      const updated: UserProfile = {
        ...current,
        defaultCurrency: mergedPrefs.defaultCurrency,
        preferences: mergedPrefs,
        updatedAt: new Date().toISOString(),
      };

      const saveRes = await this.userRepo.updatePreferences(userId as UserId, partialPrefs);
      if (!isOk(saveRes)) {
        // Still attempt save via general save
        await this.userRepo.save(updated);
      }

      return ok(updated);
    } catch (e: any) {
      return err(new Error(e?.message || 'Failed to update preferences'));
    }
  }

  async saveOnboardingDraft(
    userId: string,
    draft: SaveOnboardingDraftInput
  ): Promise<Result<OnboardingStatus>> {
    if (!this.userRepo.saveOnboardingDraft) {
      return ok('in_progress');
    }
    return this.userRepo.saveOnboardingDraft(userId as UserId, draft);
  }

  async completeOnboarding(
    userId: string,
    input: CompleteOnboardingInput
  ): Promise<Result<CompleteOnboardingResult>> {
    const validationErrors = validateCompleteOnboardingInput(input);
    const firstError = Object.values(validationErrors).find(Boolean);
    if (firstError) {
      return err(new Error(firstError));
    }

    if (!this.userRepo.completeOnboarding) {
      return ok({
        onboardingStatus: 'completed',
        onboardingVersion: 1,
        onboardingCompletedAt: new Date().toISOString(),
      });
    }

    return this.userRepo.completeOnboarding(userId as UserId, input);
  }

  async updateFinancialProfile(
    userId: string,
    profile: Partial<UserFinancialProfile>
  ): Promise<Result<UserFinancialProfile>> {
    if (!this.userRepo.updateFinancialProfile) {
      return err(new Error('Financial profile persistence is not supported by active repository'));
    }
    return this.userRepo.updateFinancialProfile(userId as UserId, profile);
  }
}
