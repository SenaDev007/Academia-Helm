import { Strategy } from 'passport-local';
import { PassportStrategy } from '@nestjs/passport';
import { Injectable, UnauthorizedException } from '@nestjs/common';
import { AuthService } from '../auth.service';

@Injectable()
export class LocalStrategy extends PassportStrategy(Strategy) {
  constructor(private authService: AuthService) {
    super({
      usernameField: 'email',
    });
  }

  async validate(email: string, password: string): Promise<any> {
    // ⭐ LOT 220 — validateUser lève désormais des UnauthorizedException avec
    //    des messages FR précis (identifiant introuvable / mot de passe
    //    incorrect + date du dernier email d'identifiants). Ce null-check
    //    reste en filet de sécurité : message FR au lieu du « Unauthorized »
    //    nu qui donnait « Email ou mot de passe incorrect » générique côté UI.
    const user = await this.authService.validateUser(email, password);
    if (!user) {
      throw new UnauthorizedException(
        'Identifiants invalides. Vérifiez votre identifiant et votre mot de passe (utilisez le mot de passe du DERNIER email d\'identifiants reçu).',
      );
    }
    return user;
  }
}

