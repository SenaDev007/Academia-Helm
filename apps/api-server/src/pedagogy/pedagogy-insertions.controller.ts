/**
 * ============================================================================
 * PEDAGOGY INSERTIONS CONTROLLER — catalogue + builders des insertions
 * ============================================================================
 * ⭐ 2026-12-18 — parité RIGOUREUSE web↔mobile des insertions enrichies
 *    (retour promoteur : « Il faut rigoureusement que toutes les insertions
 *    enrichies que nous avons au niveau web soient disponibles au niveau
 *    mobile et exactement fonctionnelles comme au niveau web »).
 *
 * Le MOBILE consomme ces endpoints pour insérer EXACTEMENT le même HTML que
 * le web (figures de géométrie du catalogue ~110 figures, formes Word,
 * graphiques, calligraphie, tableaux avancés, fractions, opérations posées).
 *
 *   GET  /pedagogy/insertions/geo-figures        — catalogue complet (~110)
 *   GET  /pedagogy/insertions/conversion-groups  — définitions de conversions
 *   POST /pedagogy/insertions/build              — build d'une insertion
 *        { kind, options } → { html }
 *
 * Kinds supportés : geo-figure · shape · graph · calligraphy · fraction ·
 * operation · table-simple · table-prop · table-pythagore · table-conversion.
 * ============================================================================
 */

import { Controller, Get, Post, Body, UseGuards, BadRequestException } from '@nestjs/common';
import { JwtAuthGuard } from '../auth/guards/jwt-auth.guard';
import { TenantGuard } from '../common/guards/tenant.guard';
import {
  GEOMETRY_FIGURE_CATEGORIES,
  GEOMETRY_FIGURE_COUNT,
} from './insertions/geometry-figures';
import { CONV_GROUPS, convDefsByGroup, convDefById, buildConversionHtml, type ConvGroup } from './insertions/conversion-tables';
import {
  buildShapeHtml,
  buildCalligraphyHtml,
  buildFraction,
  buildPosedOperation,
  buildSimpleTableHtml,
  buildPropTableHtml,
  buildPythagoreHtml,
} from './insertions/insertions-builders';
import {
  buildBarSvg, buildPieSvg, buildHistoSvg, buildLineSvg, buildRepereSvg,
} from './insertions/chart-builders';

@Controller('pedagogy/insertions')
@UseGuards(JwtAuthGuard, TenantGuard)
export class PedagogyInsertionsController {
  /** Catalogue COMPLET des figures de géométrie (maternelle → CM2). */
  @Get('geo-figures')
  getGeoFigures() {
    return {
      count: GEOMETRY_FIGURE_COUNT,
      categories: GEOMETRY_FIGURE_CATEGORIES.map((cat) => ({
        id: cat.id,
        label: cat.label,
        count: cat.items.length,
        items: cat.items.map((it) => ({
          slug: it.slug,
          label: it.label,
          keywords: it.keywords,
          svg: it.svg,
          vb: it.vb || '0 0 240 170',
        })),
      })),
    };
  }

  /** Groupes + définitions de tableaux de conversions (CE1 → CM2). */
  @Get('conversion-groups')
  getConversionGroups() {
    return {
      groups: CONV_GROUPS.map((g) => ({
        id: g,
        label: g,
        defs: convDefsByGroup(g).map((d) => ({
          id: d.id,
          variant: d.variant,
          label: d.desc,
          level: d.level,
        })),
      })),
    };
  }

  /** Construit le HTML d'une insertion — EXACTEMENT comme le web. */
  @Post('build')
  build(@Body() body: { kind?: string; options?: any }) {
    const kind = String(body?.kind || '');
    const o = body?.options || {};
    let html = '';
    switch (kind) {
      case 'geo-figure': {
        // Le catalogue est servi par GET geo-figures — ici on reconstruit le
        // wrapper web exact depuis un item connu (slug + svg + vb envoyés).
        const svg = String(o.svg || '');
        const vb = String(o.vb || '0 0 240 170');
        const label = String(o.label || 'Figure');
        if (!svg) throw new BadRequestException('svg requis pour geo-figure');
        html =
          `<span class="ah-fig" contenteditable="false" data-geo="${String(o.slug || '')}" title="${label.replace(/&/g, '&amp;').replace(/"/g, '&quot;')}" ` +
          `style="display:block;max-width:100%;"><svg viewBox="${vb}" style="max-width:100%;max-height:100%;height:auto;" xmlns="http://www.w3.org/2000/svg">${svg}</svg></span>&nbsp;`;
        break;
      }
      case 'shape': {
        html = buildShapeHtml({
          shapeId: String(o.shapeId || 'rect'),
          fill: o.fill,
          stroke: o.stroke,
          borderWidth: o.borderWidth,
          size: o.size,
        }) || '';
        break;
      }
      case 'graph': {
        const tab = String(o.tab || 'batons');
        const title = String(o.title || '');
        const rows: { label: string; value: number }[] = Array.isArray(o.rows)
          ? o.rows.map((r: any) => ({ label: String(r?.label || ''), value: Number(r?.value) || 0 }))
          : [];
        switch (tab) {
          case 'circulaire':
            html = buildPieSvg(rows, title);
            break;
          case 'histogramme':
            html = buildHistoSvg(rows, title);
            break;
          case 'courbe':
            html = buildLineSvg(rows, title);
            break;
          case 'repere': {
            html = buildRepereSvg({
              xmax: Number(o.xmax) || 8,
              ymax: Number(o.ymax) || 10,
              title: String(o.repTitle || ''),
              points: (Array.isArray(o.points) ? o.points : []).map((p: any) => ({
                x: Number(p?.x) || 0,
                y: Number(p?.y) || 0,
                label: String(p?.label || 'A'),
              })),
              line: !!o.showLine,
              connect: !!o.connect,
            });
            break;
          }
          case 'batons':
          default:
            html = buildBarSvg(rows, title, !!o.colors);
            break;
        }
        break;
      }
      case 'calligraphy': {
        html = buildCalligraphyHtml({
          lineStyle: o.lineStyle,
          linesCount: o.linesCount,
          interligne: o.interligne,
          writingStyle: o.writingStyle,
          modelText: o.modelText,
          placement: o.placement,
          renderMode: o.renderMode,
        });
        break;
      }
      case 'fraction': {
        html = buildFraction(String(o.num || '1'), String(o.den || '1'));
        break;
      }
      case 'operation': {
        html = buildPosedOperation(
          (o.kind || 'addition') as any,
          String(o.a || '0'),
          String(o.b || '0'),
          { withResult: !!o.withResult, retenues: !!o.retenues },
        );
        break;
      }
      case 'table-simple': {
        html = buildSimpleTableHtml({
          rows: o.rows,
          cols: o.cols,
          headerRow: o.headerRow,
          headerCol: o.headerCol,
          cells: o.cells,
        });
        break;
      }
      case 'table-prop': {
        html = buildPropTableHtml({
          labelA: o.labelA,
          labelB: o.labelB,
          values: o.values,
          coef: o.coef,
          autoFill: o.autoFill,
        });
        break;
      }
      case 'table-pythagore': {
        html = buildPythagoreHtml({ size: o.size, filled: o.filled });
        break;
      }
      case 'table-conversion': {
        const def = convDefById(String(o.defId || '')) ||
          convDefsByGroup(String(o.group || 'Longueurs') as ConvGroup)[0];
        if (!def) throw new BadRequestException('Définition de conversion inconnue');
        html = buildConversionHtml(def, {
          rows: o.rows,
          showExample: o.showExample,
          showNote: o.showNote,
        });
        break;
      }
      default:
        throw new BadRequestException(`kind d'insertion inconnu : ${kind}`);
    }
    return { html };
  }
}
