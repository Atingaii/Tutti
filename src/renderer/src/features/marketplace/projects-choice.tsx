import { useMemo } from 'react'
import { useTranslation } from 'react-i18next'
import type { McpProjects } from '@shared/mcp-insight'
import { SegmentedControl } from '@renderer/components/affect/segmented-control'
import { Checkbox } from '@renderer/components/ui/checkbox'
import { hostOfPath, hostPath } from '@renderer/lib/host-paths'
import { useHostScope } from '@renderer/stores/host-scope'
import { useProjectsStore } from '@renderer/stores/projects'
import { homeShort } from './model'

type ProjectsMode = 'all' | McpProjects['mode']

interface ProjectsChoiceProps {
  value: McpProjects | undefined
  onChange: (projects: McpProjects | undefined) => void
}

export function ProjectsChoice({ value, onChange }: ProjectsChoiceProps) {
  const { t } = useTranslation('marketplace')
  const scope = useHostScope()
  const all = useProjectsStore((s) => s.projects)
  const projects = useMemo(
    () => all.filter((project) => hostOfPath(project.path) === scope.hostId),
    [all, scope.hostId],
  )
  const mode: ProjectsMode = value?.mode ?? 'all'
  const paths = value?.paths ?? []
  return (
    <div className="k-mcp-projects">
      <SegmentedControl<ProjectsMode>
        size="sm"
        variant="tray"
        aria-label={t('mcp.page.projects')}
        value={mode}
        onChange={(next) => onChange(next === 'all' ? undefined : { mode: next, paths })}
        options={[
          { value: 'all', label: t('mcp.page.projectsAll') },
          { value: 'only', label: t('mcp.page.projectsOnly') },
          { value: 'except', label: t('mcp.page.projectsExcept') },
        ]}
      />
      {mode !== 'all' && (
        <ul className="k-mcp-project-list">
          {projects.length === 0 && <li className="k-mcp-muted">{t('mcp.page.noProjects')}</li>}
          {projects.map((project) => {
            const path = hostPath(project.path)
            return (
              <li key={project.path}>
                <label>
                  <Checkbox
                    checked={paths.includes(path)}
                    onCheckedChange={(checked) =>
                      onChange({
                        mode,
                        paths:
                          checked === true
                            ? [...paths, path]
                            : paths.filter((item) => item !== path),
                      })
                    }
                  />
                  <span className="min-w-0 max-w-1/2 shrink-0 truncate" title={project.name}>
                    {project.name}
                  </span>
                  <code className="k-mkt-mono" title={path}>
                    {homeShort(path)}
                  </code>
                </label>
              </li>
            )
          })}
        </ul>
      )}
    </div>
  )
}

export function SkillProjectsField(props: ProjectsChoiceProps) {
  const { t } = useTranslation('marketplace')
  return (
    <div className="tutti-sd__field">
      <span className="k-mkt-values__label">{t('mcp.page.projects')}</span>
      <ProjectsChoice {...props} />
    </div>
  )
}
