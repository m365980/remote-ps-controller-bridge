import { NotFoundError, ValidationError } from '../errors.js';
import type { IUserRepository } from '../repositories/interfaces.js';
import { type PrivateUserProfile, toPrivateUser } from '../types.js';

export interface ProfileUpdateInput {
  displayName?: unknown;
  bio?: unknown;
  avatarUrl?: unknown;
}

export class ProfileService {
  private readonly users: IUserRepository;
  private readonly isUserOnline: (userId: string) => boolean;

  constructor(deps: {
    users: IUserRepository;
    isUserOnline?: (userId: string) => boolean;
  }) {
    this.users = deps.users;
    this.isUserOnline = deps.isUserOnline ?? (() => false);
  }

  public getMyProfile(userId: string): PrivateUserProfile {
    const user = this.users.findById(userId);
    if (!user) {
      throw new NotFoundError('User not found.');
    }
    return toPrivateUser(user, this.isUserOnline(user.id));
  }

  public updateMyProfile(userId: string, input: ProfileUpdateInput): PrivateUserProfile {
    const patch: {
      displayName?: string;
      bio?: string;
      avatarUrl?: string | null;
      updatedAt: string;
    } = {
      updatedAt: new Date().toISOString(),
    };

    if (input.displayName !== undefined) {
      if (typeof input.displayName !== 'string') {
        throw new ValidationError('displayName must be a string.');
      }
      const trimmed = input.displayName.trim();
      if (trimmed.length < 1 || trimmed.length > 48) {
        throw new ValidationError('displayName must be 1-48 characters.');
      }
      patch.displayName = trimmed;
    }

    if (input.bio !== undefined) {
      if (typeof input.bio !== 'string') {
        throw new ValidationError('bio must be a string.');
      }
      const trimmed = input.bio.trim();
      if (trimmed.length > 240) {
        throw new ValidationError('bio must be at most 240 characters.');
      }
      patch.bio = trimmed;
    }

    if (input.avatarUrl !== undefined) {
      if (input.avatarUrl === null || input.avatarUrl === '') {
        patch.avatarUrl = null;
      } else if (typeof input.avatarUrl === 'string') {
        const trimmed = input.avatarUrl.trim();
        if (trimmed.length > 512) {
          throw new ValidationError('avatarUrl must be at most 512 characters.');
        }
        try {
          const parsed = new URL(trimmed);
          if (parsed.protocol !== 'https:' && parsed.protocol !== 'http:') {
            throw new Error('invalid scheme');
          }
          patch.avatarUrl = parsed.toString();
        } catch {
          throw new ValidationError('avatarUrl must be a valid http(s) URL.');
        }
      } else {
        throw new ValidationError('avatarUrl must be a string or null.');
      }
    }

    const updated = this.users.updateProfile(userId, patch);
    if (!updated) {
      throw new NotFoundError('User not found.');
    }
    return toPrivateUser(updated, this.isUserOnline(updated.id));
  }
}
