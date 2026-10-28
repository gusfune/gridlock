/**
 * AI-generated (Claude, OmniWM comparison follow-up): "Grid: Find Window" lists every managed window
 * by workspace and cell, and focuses the selection. It reads the layout through the control socket.
 */
import { Action, ActionPanel, closeMainWindow, Icon, List, PopToRootType, showToast, Toast } from "@raycast/api"
import { useEffect, useState } from "react"
import { fetchSnapshot, focusWindow, type Snapshot } from "./socket.ts"
import { groupWindows } from "./window-list.ts"

const focus = async (id: number): Promise<void> => {
  try {
    await focusWindow(id)
    await closeMainWindow({ popToRootType: PopToRootType.Immediate })
  } catch (error) {
    await showToast({ style: Toast.Style.Failure, title: "Gridlock", message: String((error as Error).message) })
  }
}

const FindWindow = () => {
  const [snapshot, setSnapshot] = useState<Snapshot>()
  const [error, setError] = useState<string>()

  useEffect(() => {
    fetchSnapshot().then(setSnapshot, (reason: Error) => setError(reason.message))
  }, [])

  if (error) {
    return (
      <List>
        <List.EmptyView icon={Icon.Warning} title="Gridlock" description={error} />
      </List>
    )
  }
  return (
    <List isLoading={!snapshot} searchBarPlaceholder="Search windows by app, title, or cell">
      {groupWindows(snapshot?.windows ?? []).map(([section, windows]) => (
        <List.Section key={section} title={section}>
          {windows.map((window) => (
            <List.Item
              key={window.id}
              title={window.title || "Untitled"}
              subtitle={window.app}
              keywords={[window.app, window.cell ?? "", window.workspace ?? ""]}
              accessories={[
                ...(window.cell ? [{ tag: window.cell }] : []),
                ...(window.id === snapshot?.focusedWindow ? [{ icon: Icon.Eye, tooltip: "Focused" }] : []),
              ]}
              actions={
                <ActionPanel>
                  <Action title="Focus Window" icon={Icon.AppWindow} onAction={() => focus(window.id)} />
                </ActionPanel>
              }
            />
          ))}
        </List.Section>
      ))}
    </List>
  )
}

// Raycast loads a command from the default export.
export default FindWindow
