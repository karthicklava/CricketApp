import {
  CanActivate,
  ExecutionContext,
  ForbiddenException,
  Injectable,
  ServiceUnavailableException,
  UnauthorizedException,
} from '@nestjs/common';

@Injectable()
export class SyncGuard implements CanActivate {
  async canActivate(context: ExecutionContext): Promise<boolean> {
    const request = context.switchToHttp().getRequest<{
      headers: { authorization?: string };
      params: { matchId: string };
    }>();
    const authorization = request.headers.authorization;
    if (!authorization || !/^Bearer \S+$/i.test(authorization)) {
      throw new UnauthorizedException();
    }

    const url = process.env.SUPABASE_URL;
    const apiKey = process.env.SUPABASE_ANON_KEY;
    if (!url || !apiKey) {
      throw new ServiceUnavailableException('Scoring authorization is unavailable');
    }

    // Supabase verifies the caller's token and resolves the profile from its trusted claims.
    const headers = { authorization, apikey: apiKey };
    const profileId = await this.read(
      new URL('/rest/v1/rpc/current_profile_id', url),
      { headers: { ...headers, 'Content-Type': 'application/json' }, method: 'POST', body: '{}' },
    );
    if (typeof profileId !== 'string' || !profileId) {
      throw new ForbiddenException();
    }

    // Participant read access alone does not authorize scoring.
    const match = new URL('/rest/v1/matches', url);
    match.search = new URLSearchParams({
      select: 'id',
      id: `eq.${request.params.matchId}`,
      created_by_profile_id: `eq.${profileId}`,
      deleted_at: 'is.null',
      limit: '1',
    }).toString();
    const rows = await this.read(match, { headers });
    if (!Array.isArray(rows) || rows.length !== 1 || rows[0]?.id !== request.params.matchId) {
      throw new ForbiddenException();
    }

    return true;
  }

  private async read(url: URL, init: RequestInit): Promise<unknown> {
    try {
      const response = await fetch(url, { ...init, redirect: 'error', signal: AbortSignal.timeout(5000) });
      if (response.status === 401) throw new UnauthorizedException();
      if (response.status === 403) throw new ForbiddenException();
      if (response.ok) return await response.json();
    } catch (error) {
      if (error instanceof UnauthorizedException || error instanceof ForbiddenException) throw error;
    }
    throw new ServiceUnavailableException('Scoring authorization is unavailable');
  }
}
