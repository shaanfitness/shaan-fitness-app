import { useMutation } from '@tanstack/react-query'
import { useNavigate } from 'react-router-dom'
import { useMe } from '../auth'
import { memberChatKey } from '../db/chat'
import { useToast } from './toast'
import { Icon } from './ui'

// The team opens a chat with a client from the client's page.
export function MessageClientButton({ memberId, className = 'btn btn-sm' }: { memberId: string; className?: string }) {
  const me = useMe()
  const navigate = useNavigate()
  const toast = useToast()
  const go = useMutation({
    mutationFn: () => memberChatKey(me.studioId, memberId),
    onSuccess: (key) => { if (key) navigate(`/chat/with/${encodeURIComponent(key)}`); else toast('This client can’t be messaged.') },
    onError: (e: Error) => toast(e.message),
  })
  return <button type="button" className={className} disabled={go.isPending} onClick={() => go.mutate()} data-message-client><Icon name="chat" size={16} />Message in the app</button>
}
